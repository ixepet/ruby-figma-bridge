# lib/js_kit.rb
# figma-bridge 注入 use_figma 的 JS 辅助工具包（figma-write --with_kit=1 自动前置）。
# 每一条都来自 docs/debug-log-养宠情况-2026-12.md 的实战结论，不要随手删。

module FigmaBridge
  JS_KIT = <<~'JS'
    // ===== figma-bridge JS_KIT（use_figma 内全局可用）=====
    const FB = {
      NL: String.fromCharCode(10), // 多行文字别用 "\n"，外层模板会提前转义（debug log 失败3）
      // 仅支持 #RGB / #RRGGBB（不含 alpha）；3 位自动展开为 6 位
      hex(h) {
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
      absOf(n) { let x = n.x, y = n.y, p = n.parent; while (p && p.type !== "PAGE") { x += p.x; y += p.y; p = p.parent; } return { x, y }; },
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
      async coverText(root, t, label, bgHex) {
        const a = FB.absOf(t), ra = FB.absOf(root), pad = 6;
        const bg = FB.rect(a.x - ra.x - pad, a.y - ra.y - 4, t.width + pad * 2, t.height + 8, 6, bgHex || "#6db8b4");
        bg.name = "按钮文案遮盖";
        root.appendChild(bg);
        const nt = await FB.mkText(label, t.fontSize, "Medium", "#ffffff", a.x - ra.x, a.y - ra.y);
        root.appendChild(nt);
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
    };
  JS
end
