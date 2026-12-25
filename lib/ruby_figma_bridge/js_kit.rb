# lib/js_kit.rb
# figma-bridge 注入 use_figma 的 JS 辅助工具包（figma-write --with_kit=1 自动前置）。
# 每一条都来自 docs/debug-log-养宠情况-2026-12.md 的实战结论，不要随手删。

module RubyFigmaBridge
  JS_KIT = <<~'JS'
    // ===== figma-bridge JS_KIT（use_figma 内全局可用）=====
    const FB = {
      NL: String.fromCharCode(10), // 多行文字别用 "\n"，外层模板会提前转义（debug log 失败3）
      // 仅支持 #RGB / #RRGGBB（不含 alpha）；3 位自动展开为 6 位
      hex(h) {
        if (typeof h !== "string" || !/^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$/.test(h)) {
          throw new Error("FB.hex: 期望 #RGB 或 #RRGGBB，收到 " + h);
        }
        let s = h.replace("#", "");
        if (s.length === 3) s = s[0] + s[0] + s[1] + s[1] + s[2] + s[2];
        return { r: parseInt(s.slice(0, 2), 16) / 255, g: parseInt(s.slice(2, 4), 16) / 255, b: parseInt(s.slice(4, 6), 16) / 255 };
      },
      _fonts: null,
      async fonts() { if (!FB._fonts) FB._fonts = await figma.listAvailableFontsAsync(); return FB._fonts; },
      // 绝不猜测不存在的字体 family（debug log 失败1：Source Han Sans CN 未安装会直接抛错）
      async pickFont(preferFamily, style) {
        const fonts = await FB.fonts();
        const fams = [...new Set(fonts.map(f => f.fontName.family))];
        let fam = fams.includes(preferFamily) ? preferFamily
                : fams.includes("Alibaba PuHuiTi") ? "Alibaba PuHuiTi" : fams[0];
        const styles = fonts.filter(f => f.fontName.family === fam).map(f => f.fontName.style);
        const st = styles.includes(style) ? style : (styles.includes("Regular") ? "Regular" : styles[0]);
        return { family: fam, style: st };
      },
      async mkText(str, size, style, colorHex, x, y, preferFamily) {
        const fn = await FB.pickFont(preferFamily || "Source Han Sans CN", style || "Regular");
        await figma.loadFontAsync({ family: fn.family, style: fn.style });
        const t = figma.createText();
        t.fontName = { family: fn.family, style: fn.style };
        t.characters = str; t.fontSize = size;
        t.fills = [{ type: "SOLID", color: FB.hex(colorHex) }];
        t.x = x; t.y = y;
        return t;
      },
      async cloneOf(id) { try { const n = await figma.getNodeByIdAsync(id); return n ? n.clone() : null; } catch (e) { return null; } },
      // 绝对坐标（沿 parent 链累加）
      absOf(n) { if (n && n.type === "PAGE") return { x: 0, y: 0 }; let x = n.x, y = n.y, p = n.parent; while (p && p.type !== "PAGE") { x += p.x; y += p.y; p = p.parent; } return { x, y }; },
      // 铁律：子节点挂到非原点父 frame 前，先把"绝对坐标"的子节点校正为相对坐标（debug log 失败7）
      fixChildren(frame) { const a = FB.absOf(frame); for (const c of [...frame.children]) { c.x -= a.x; c.y -= a.y; } },
      rect(x, y, w, h, r, fillHex, strokeHex) {
        const n = figma.createRectangle();
        n.x = x; n.y = y; n.resize(w, h); n.cornerRadius = r;
        n.fills = fillHex ? [{ type: "SOLID", color: FB.hex(fillHex) }] : [];
        if (strokeHex) { n.strokes = [{ type: "SOLID", color: FB.hex(strokeHex) }]; n.strokeWeight = 1; }
        return n;
      },
      //坑（v4）：本环境 effects 校验要求每项带 blendMode，缺它会整段抛错。
      // catch 内 console.warn，不静默吞掉——静默失败会让«阴影没加上»难以排查（v4 血泪教训）
      shadow(n, a, y, r) {
        try { n.effects = [{ type: "DROP_SHADOW", color: { r: 0, g: 0, b: 0, a: a === undefined ? 0.08 : a }, offset: { x: 0, y: y === undefined ? 2 : y }, radius: r === undefined ? 10 : r, spread: 0, visible: true, blendMode: "NORMAL" }]; }
        catch (e) { try { console.warn("FB.shadow 设置失败: " + e.message); } catch (e2) {} }
      },
      // 跨页面克隆并挂载：clone 后 appendChild 移动到目标父节点，再设相对坐标（v4 验证可用；整帧 clone 可直接当弹窗背景页）
      async cloneInto(id, parent, x, y, name) {
        const n = await FB.cloneOf(id);
        if (!n) return null;
        parent.appendChild(n); n.x = x; n.y = y;
        if (name) n.name = name;
        return n;
      },
      // 按名寻址：命名即地址（v4 修复脚本全部靠名字定位节点，见 docs/layer-organization.md）
      byName(parent, name) { return parent.children.find(c => c.name === name) || null; },
      byNameAll(parent, frag) { return parent.children.filter(c => c.name.indexOf(frag) >= 0); },
      // 颜色绑定到变量：paint.boundVariables 才是本环境可用的姿势（setBoundVariableForPaint 会报 field 校验错）
      // 范围说明：仅绑定 fills[0] 且要求 SOLID 填充；多 fill、stroke 绑定暂不支持
      async bindPaint(node, frag) {
        const vars = await figma.variables.getLocalVariablesAsync();
        const v = vars.find(v => v.name.toLowerCase().indexOf(frag.toLowerCase()) >= 0);
        if (v && node.fills[0] && node.fills[0].type === "SOLID") {
          node.fills = [{ ...node.fills[0], boundVariables: { color: { type: "VARIABLE_ALIAS", id: v.id } } }];
          return v.name;
        }
        return null;
      },
      // 组件实例里的文字删不掉、appendChild 也被拒 → 同色遮盖+叠新字，挂到 root（坐标转成相对 root）
      async coverText(root, t, label, bgHex, created) {
        const a = FB.absOf(t), ra = FB.absOf(root), pad = 6;
        const bg = FB.rect(a.x - ra.x - pad, a.y - ra.y - 4, t.width + pad * 2, t.height + 8, 6, bgHex || "#6db8b4");
        bg.name = "按钮文案遮盖";
        root.appendChild(bg);
        if (created) created.push(bg.id);
        const nt = await FB.mkText(label, t.fontSize, "Medium", "#ffffff", a.x - ra.x, a.y - ra.y);
        root.appendChild(nt);
        if (created) created.push(nt.id);
        return nt;
      },
      // 素材挑选：优先名字含「宠物立绘」的实例子节点；huaban-* 多半是半透明波纹装饰，别拿去当主体图
      async findPetImages(src) {
        return src.findAll(n => n.name.indexOf("宠物立绘") >= 0 && n.fills && n.fills.some(f => f.type === "IMAGE")).map(n => n.id);
      },
      // 居中文字：务必 await！否则拿 m.children[-1] 会抓错节点（v3 踩坑：文字 x 被算成负数）
      async centerText(parent, str, size, style, colorHex, cy, maxW) {
        const t = await FB.mkText(str, size, style, colorHex, 0, cy);
        t.x = (maxW - t.width) / 2;
        parent.appendChild(t);
        return t;
      },
      // ===== 以下为 v0.11.0 新增：对齐 Figma 官方 figma-use 最佳实践 =====
      // 官方文档：https://github.com/figma/mcp-server-guide/blob/main/skills/figma-use/references/plugin-api-patterns.md

      // 节点类型检查（官方 gotchas：访问属性前必须检查类型，否则 TypeError）
      isType(n, type) { return n && n.type === type; },
      isFrame(n) { return n && (n.type === "FRAME" || n.type === "COMPONENT" || n.type === "INSTANCE"); },
      hasLayout(n) { return n && "layoutMode" in n && n.layoutMode !== "NONE"; },

      // 官方推荐：布局容器优先用 createAutoLayout 而非 createFrame
      // 关键顺序（官方 plugin-api-patterns）：
      //   1. createAutoLayout（默认 HORIZONTAL，双轴 HUG）
      //   2. 先 resize() 再设 sizing modes（resize 会静默重置为 FIXED）
      //   3. 先 appendChild 到父节点，再设 FILL/HUG（否则报错）
      createAutoLayout(direction, name) {
        const f = figma.createAutoLayout(direction === "VERTICAL" ? "VERTICAL" : "HORIZONTAL");
        if (name) f.name = name;
        return f;
      },

      // 设置 auto-layout 属性的安全封装（先 resize 再设 sizing mode）
      // opts: { width, height, direction, itemSpacing, padding, primarySizing, counterSizing, primaryAlign, counterAlign }
      configAutoLayout(frame, opts) {
        const o = opts || {};
        // 普通 frame 只有在显式提供 direction 时才允许转换；缺少 direction 时不能静默返回“成功”。
        if (!FB.hasLayout(frame) && !o.direction) {
          try { console.warn("FB.configAutoLayout: 普通 frame 必须提供 direction 才能转换: " + frame.name); } catch (e) {}
          return frame;
        }
        // 关键顺序：先 resize（会重置 layoutSizing），再设置 layoutMode 和 sizing。
        if (o.width !== undefined || o.height !== undefined) {
          frame.resize(o.width !== undefined ? o.width : frame.width,
                       o.height !== undefined ? o.height : frame.height);
        }
        if (o.direction) frame.layoutMode = o.direction;
        if (o.itemSpacing !== undefined) frame.itemSpacing = o.itemSpacing;
        if (o.padding !== undefined) {
          const p = typeof o.padding === "number" ? { top: o.padding, right: o.padding, bottom: o.padding, left: o.padding } : o.padding;
          if (p.top !== undefined) frame.paddingTop = p.top;
          if (p.right !== undefined) frame.paddingRight = p.right;
          if (p.bottom !== undefined) frame.paddingBottom = p.bottom;
          if (p.left !== undefined) frame.paddingLeft = p.left;
        }
        // sizing modes 放在 resize 之后设置
        if (o.primarySizing) frame.primaryAxisSizingMode = o.primarySizing;
        if (o.counterSizing) frame.counterAxisSizingMode = o.counterSizing;
        if (o.primaryAlign) frame.primaryAxisAlignItems = o.primaryAlign;
        if (o.counterAlign) frame.counterAxisAlignItems = o.counterAlign;
        return frame;
      },

      // 将子节点设为绝对定位（排除出 auto-layout 流，类似 CSS position: absolute）
      // 官方：layoutPositioning: "ABSOLUTE" 后才能设 x/y 和 constraints
      absPos(node, x, y) {
        if (!FB.hasLayout(node.parent)) {
          try { console.warn("FB.absPos: 父节点不是 auto-layout，直接设 x/y 即可: " + node.name); } catch (e) {}
          node.x = x; node.y = y;
          return node;
        }
        node.layoutPositioning = "ABSOLUTE";
        node.x = x; node.y = y;
        return node;
      },

      // 普通父节点下按相对坐标移动；auto-layout 的 AUTO 流内子节点必须先改顺序/间距，
      // 不能假装 x/y 偏移会生效。显式 ABSOLUTE 子节点允许移动。
      moveNode(node, dx, dy) {
        if (!node) throw new Error("FB.moveNode: node 为空");
        if (FB.hasLayout(node.parent) && node.layoutPositioning !== "ABSOLUTE") {
          throw new Error("FB.moveNode: auto-layout 流内子节点不能直接改 x/y；请使用 reorder_children/set_item_spacing 或先设为 ABSOLUTE");
        }
        node.x += dx; node.y += dy;
        return node;
      },

      // layoutSizing* 的真实枚举是 FIXED/HUG/FILL；AUTO 仅兼容旧 recipe，映射为 HUG。
      sizingValue(value) {
        if (value === undefined || value === null || value === "") return null;
        const normalized = value === "AUTO" ? "HUG" : value;
        if (["FIXED", "HUG", "FILL"].indexOf(normalized) < 0) {
          throw new Error("FB.setSizing: 非法 layoutSizing 值 " + value + "（期望 FIXED/HUG/FILL）");
        }
        return normalized;
      },
      // 先完整校验两个轴，再写入，避免 horizontal 成功、vertical 失败时留下半状态。
      setSizing(node, horizontal, vertical) {
        if (!node) throw new Error("FB.setSizing: node 为空");
        const h = FB.sizingValue(horizontal), v = FB.sizingValue(vertical);
        if (!h && !v) throw new Error("FB.setSizing: horizontal/vertical 至少一个必须为 FIXED/HUG/FILL");
        const parentLayout = FB.hasLayout(node.parent);
        const validate = (axis, value) => {
          if (!value || value === "FIXED") return; // FIXED always works
          if (value === "HUG") {
            const allowed = FB.hasLayout(node) || (node.type === "TEXT" && parentLayout);
            if (!allowed) throw new Error("FB.setSizing: " + axis + "=HUG 仅适用于 auto-layout frame 或其文本子节点");
            return;
          }
          // FILL 只适用于 auto-layout 的非绝对定位子节点。
          if (!parentLayout || node.layoutPositioning === "ABSOLUTE") {
            throw new Error("FB.setSizing: " + axis + "=FILL 需要 auto-layout 父节点且子节点不能为 ABSOLUTE");
          }
        };
        validate("Horizontal", h); validate("Vertical", v);
        if (h) node.layoutSizingHorizontal = h;
        if (v) node.layoutSizingVertical = v;
        return node;
      },

      // 收集受影响的节点 ID（官方模式：use_figma 调用间无状态持久化，必须返回 ID 供后续引用）
      // 用法：在脚本末尾 return FB.collectIds(created, mutated)
      collectIds(created, mutated, removed) {
        // 同时兼容既有节点数组和编译器在操作前捕获的 ID 字符串（remove 后节点可能已失效）。
        const ids = list => [...new Set((list || []).map(n => typeof n === "string" ? n : n && n.id).filter(Boolean))];
        const removedNodeIds = ids(removed);
        const active = list => ids(list).filter(id => removedNodeIds.indexOf(id) < 0);
        return {
          createdNodeIds: active(created),
          mutatedNodeIds: active(mutated),
          removedNodeIds
        };
      },

      // 安全的页面切换（官方 gotchas：每次 use_figma 调用只设置一次当前页面，禁止页面循环）
      // 本环境 figma.notify 不存在，用 console.warn 替代
      async switchPage(pageName) {
        const pages = figma.root.children;
        const page = pages.find(p => p.name === pageName);
        if (!page) {
          try { console.warn("FB.switchPage: 页面不存在: " + pageName); } catch (e) {}
          return null;
        }
        await figma.setCurrentPageAsync(page);
        return page;
      },

      // 创建节点后自动处理 (0,0) 堆叠问题（官方：每个 create*() 都将节点放在 (0,0)）
      // 直接 append 到 page 的多个节点会全部堆叠在原点
      placeAt(node, x, y) {
        node.x = x || 0;
        node.y = y || 0;
        return node;
      },

      // ===== v0.16.5 新增：Auto Layout 结构性辅助方法 =====
      // 设计动机：report 中 Body 手工定位（lint R9 建议 Auto Layout）、
      // 第三分区"色块+标签"手工对齐 1-3px 振荡——需要一键转换 + wrap 能力。
      // 参考：UiChemy Auto Layout 检查清单 / Locofy Group layers / Figma MCP Rule 12a

      // --- convertFrameToAutoLayout(frame, opts?) ---
      // 把手工定位的普通 frame（layoutMode=NONE）转为 auto layout。
      // 自动推断 direction / itemSpacing / padding，子节点按主轴排序后参与布局。
      // opts: { direction?, itemSpacing?, padding?, primarySizing?, counterSizing?,
      //        primaryAlign?, counterAlign?, sortByAxis? }
      // 返回：修改后的 frame；失败（无子节点）返回 null
      convertFrameToAutoLayout(frame, opts) {
        if (!frame || !frame.children || frame.children.length === 0) {
          try { console.warn("FB.convertFrameToAutoLayout: frame 无子节点"); } catch (e) {}
          return null;
        }
        if (FB.hasLayout(frame)) {
          try { console.warn("FB.convertFrameToAutoLayout: frame 已是 auto-layout（" + frame.layoutMode + "）"); } catch (e) {}
          return frame;
        }
        const o = opts || {};
        const children = [...frame.children];

        // 1. 推断 direction（按子节点中心坐标的标准差）
        const centers = children.map(c => ({ c, cx: c.x + c.width / 2, cy: c.y + c.height / 2 }));
        const meanX = centers.reduce((s, p) => s + p.cx, 0) / centers.length;
        const meanY = centers.reduce((s, p) => s + p.cy, 0) / centers.length;
        const stdX = Math.sqrt(centers.reduce((s, p) => s + (p.cx - meanX) ** 2, 0) / centers.length);
        const stdY = Math.sqrt(centers.reduce((s, p) => s + (p.cy - meanY) ** 2, 0) / centers.length);
        const direction = o.direction || (stdY > stdX ? "VERTICAL" : "HORIZONTAL");

        // 2. 按主轴排序子节点（Figma children 顺序决定 auto layout 视觉顺序）
        const axis = o.sortByAxis || (direction === "VERTICAL" ? "cy" : "cx");
        centers.sort((a, b) => a[axis] - b[axis]);
        // children 是只读属性；必须通过 insertChild 重排，不能直接赋值。
        centers.forEach((p, index) => frame.insertChild(index, p.c));

        // 3. 推断 itemSpacing（取主轴上相邻子节点的间隙中位数）
        let itemSpacing = o.itemSpacing;
        if (itemSpacing === undefined) {
          const gaps = [];
          for (let i = 1; i < centers.length; i++) {
            const prev = centers[i - 1], cur = centers[i];
            // 主轴方向上：如果 cur 中心在 prev 之后，间隙 = cur.start - prev.end
            if (direction === "VERTICAL") {
              const prevEnd = prev.c.y + prev.c.height;
              const curStart = cur.c.y;
              if (curStart >= prevEnd) gaps.push(curStart - prevEnd);
            } else {
              const prevEnd = prev.c.x + prev.c.width;
              const curStart = cur.c.x;
              if (curStart >= prevEnd) gaps.push(curStart - prevEnd);
            }
          }
          if (gaps.length > 0) {
            gaps.sort((a, b) => a - b);
            itemSpacing = gaps[Math.floor(gaps.length / 2)];
          } else {
            itemSpacing = 8; // 兜底
          }
        }

        // 4. padding 默认 0（与原 frame 视觉保持一致）
        const padding = o.padding !== undefined ? o.padding : 0;

        // 5. 默认双轴 FIXED，优先保持原 frame 尺寸；调用方可显式选择 AUTO。
        const primarySizing = o.primarySizing || "FIXED";
        const counterSizing = o.counterSizing || "FIXED";

        // 6. configAutoLayout 会先 resize，再设置 layoutMode/sizing。
        //    转换后必须验证 postcondition，不能只记录日志就视为成功。
        FB.configAutoLayout(frame, {
          width: frame.width, height: frame.height,
          direction, itemSpacing, padding,
          primarySizing, counterSizing,
          primaryAlign: o.primaryAlign, counterAlign: o.counterAlign
        });
        if (!FB.hasLayout(frame) || frame.layoutMode !== direction) {
          throw new Error("FB.convertFrameToAutoLayout: layoutMode 转换后验证失败");
        }
        if (frame.primaryAxisSizingMode !== primarySizing || frame.counterAxisSizingMode !== counterSizing) {
          throw new Error("FB.convertFrameToAutoLayout: sizing 转换后验证失败");
        }

        try { console.log("FB.convertFrameToAutoLayout: " + frame.name + " → " + direction
          + " itemSpacing=" + itemSpacing + " children=" + children.length); } catch (e) {}
        return frame;
      },

      // --- wrapInFrame(children, name, layoutMode?) ---
      // 把一组兄弟节点包进新 frame，appendChild 后自动把绝对坐标转为相对坐标。
      // 如果指定 layoutMode，新 frame 自动设为 auto layout。
      // children 可以是 node 数组，也可以是单个 node。
      // 返回：新 frame；失败返回 null
      wrapInFrame(children, name, layoutMode) {
        if (!children) { try { console.warn("FB.wrapInFrame: children 为空"); } catch (e) {} return null; }
        const arr = Array.isArray(children) ? children : [children];
        if (arr.length === 0 || arr.some(c => !c)) return null;
        if (layoutMode && ["HORIZONTAL", "VERTICAL"].indexOf(layoutMode) < 0) {
          throw new Error("FB.wrapInFrame: 非法 layoutMode " + layoutMode);
        }
        const parent = arr[0].parent;
        if (!parent || arr.some(c => c.parent !== parent)) {
          try { console.warn("FB.wrapInFrame: targets 必须存在且属于同一个 parent"); } catch (e) {}
          return null;
        }

        // 移动前保存 canvas 绝对坐标，后续所有坐标都显式换算，不依赖 appendChild 的隐式行为。
        const entries = arr.map(c => ({ c, abs: FB.absOf(c) }));
        const xs = entries.map(e => e.abs.x).concat(entries.map(e => e.abs.x + e.c.width));
        const ys = entries.map(e => e.abs.y).concat(entries.map(e => e.abs.y + e.c.height));
        const minX = Math.min(...xs), maxX = Math.max(...xs);
        const minY = Math.min(...ys), maxY = Math.max(...ys);
        const parentAbs = FB.absOf(parent);

        // 先创建普通 frame，避免子节点在挂载过程中提前参与 auto-layout 流。
        const frame = figma.createFrame();
        frame.name = name || "Frame";
        frame.resize(maxX - minX, maxY - minY);
        parent.appendChild(frame);
        frame.x = minX - parentAbs.x;
        frame.y = minY - parentAbs.y;

        entries.forEach(e => {
          frame.appendChild(e.c);
          e.c.x = e.abs.x - minX;
          e.c.y = e.abs.y - minY;
        });

        if (layoutMode) FB.convertFrameToAutoLayout(frame, { direction: layoutMode });
        return frame;
      },

      // --- sortChildrenByPosition(frame, axis) ---
      // 按子节点中心坐标排序 frame.children 数组（auto layout 子节点顺序决定视觉位置）。
      // axis: "x" / "y" / "center_x" / "center_y"；默认 "y"（垂直方向从上到下）
      // 返回：排序后的子节点数组
      sortChildrenByPosition(frame, axis) {
        if (!frame || !frame.children || frame.children.length === 0) return [];
        const ax = axis || "y";
        const sorted = [...frame.children].sort((a, b) => {
          if (ax === "x") return a.x - b.x;
          if (ax === "y") return a.y - b.y;
          if (ax === "center_x") return (a.x + a.width / 2) - (b.x + b.width / 2);
          if (ax === "center_y") return (a.y + a.height / 2) - (b.y + b.height / 2);
          return a.y - b.y;
        });
        sorted.forEach((child, index) => frame.insertChild(index, child));
        return sorted;
      },

      // --- reparent(node, newParent, position?) ---
      // 把节点挂到新 parent 下（appendChild 自动从旧 parent 移除）。
      // position: "first" / "last" / { x, y }（绝对坐标）；默认 "last"
      // 如果 newParent 是 auto layout，默认设为参与布局（非 ABSOLUTE）
      reparent(node, newParent, position) {
        if (!node || !newParent) { try { console.warn("FB.reparent: 节点或新 parent 为空"); } catch (e) {} return null; }
        if (position && position !== "first" && position !== "last" && typeof position !== "object") {
          throw new Error("FB.reparent: position 仅支持 first/last 或 {x, y}");
        }
        if (position && typeof position === "object" &&
            (typeof position.x !== "number" || (position.y !== undefined && typeof position.y !== "number"))) {
          throw new Error("FB.reparent: 绝对 position 需要数值 x，以及可选的数值 y");
        }

        // appendChild 前保存节点和目标 parent 的 canvas 坐标。
        const abs = FB.absOf(node), parentAbs = FB.absOf(newParent);
        newParent.appendChild(node);

        // {x, y} 按 canvas 绝对坐标解释，再换算为新 parent 的本地坐标。
        if (position && typeof position === "object") {
          const localX = position.x - parentAbs.x;
          const localY = (position.y === undefined ? abs.y : position.y) - parentAbs.y;
          if (FB.hasLayout(newParent)) FB.absPos(node, localX, localY);
          else { node.x = localX; node.y = localY; }
          return node;
        }

        // 普通 parent 默认保持节点原来的 canvas 位置。
        if (!FB.hasLayout(newParent)) {
          node.x = abs.x - parentAbs.x;
          node.y = abs.y - parentAbs.y;
          return node;
        }

        node.layoutPositioning = "AUTO";
        if (position === "first") newParent.insertChild(0, node);
        // position === "last" 或未指定时，appendChild 已放在末尾。
        return node;
      },
    };

    // ===== Recipe 编译产物使用的全局 helper（必须与 JS_KIT 一起注入）=====
    async function findNodeByPath(path) {
      if (typeof path !== "string" || path.length === 0) throw new Error("findNodeByPath: path 必须是非空字符串");
      if (/^\d+:\d+$/.test(path)) {
        const node = await figma.getNodeByIdAsync(path);
        if (!node) return null;
        let page = node;
        while (page && page.type !== "PAGE") page = page.parent;
        return page === figma.currentPage ? node : null;
      }
      const all = figma.currentPage.findAll(() => true);
      const exact = all.filter(n => n.name === path);
      const hierarchical = all.filter(n => {
        const names = [];
        let current = n;
        while (current && current.type !== "PAGE") { names.unshift(current.name); current = current.parent; }
        return names.join("/") === path;
      });
      const matches = hierarchical.length > 0 ? hierarchical : exact;
      if (matches.length === 1) return matches[0];
      if (matches.length > 1) throw new Error("findNodeByPath: 路径不唯一 " + path + "（" + matches.map(n => n.id).join(", ") + "）");
      return null;
    }

    async function setTextContent(node, value) {
      if (!node || node.type !== "TEXT") throw new Error("setTextContent: 目标不是 TEXT 节点");
      // canonical recipe：先读取并加载当前字体及所有 styled segments，再修改 characters。
      const segments = node.characters.length > 0 ? node.getStyledTextSegments(["fontName"]) : [{ fontName: node.fontName }];
      const fonts = new Map();
      for (const segment of segments) {
        const font = segment.fontName;
        if (!font || font === figma.mixed) throw new Error("setTextContent: 无法确定当前字体，请先显式设置 fontName");
        fonts.set(font.family + "\n" + font.style, { family: font.family, style: font.style });
      }
      for (const font of fonts.values()) await figma.loadFontAsync(font);
      node.characters = String(value);
      return node;
    }

    async function setFillColor(node, hex) {
      if (!node || !("fills" in node)) throw new Error("setFillColor: 目标不支持 fills");
      node.fills = [{ type: "SOLID", color: FB.hex(hex) }];
      return node;
    }

    async function coverText(node, label, bgHex, created) {
      if (!node || node.type !== "TEXT" || !node.parent) throw new Error("coverText: 目标必须是拥有 parent 的 TEXT 节点");
      return FB.coverText(node.parent, node, label, bgHex, created);
    }
  JS
end
