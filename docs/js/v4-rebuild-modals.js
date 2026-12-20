// v4 两个弹窗页重建脚本（823:186 确认更换宠物 / 823:285 增加萌宠币）
// 做法：整帧 clone 深色列表页 820:186 当背景 → 50% 黑遮罩 → 参考图取色白弹窗（→ toast）
// 通过 use_figma 执行；分两次调用（每次重建一个 frame，控制 60s budget）
// 下方为「增加萌宠币」版本；「确认更换宠物」只需把 m2 段替换为：
//   m1 320x212@(41,331)：标题「确认更换宠物」17Bold#24352B@24、正文「是否确定领养「砚隐秋宁」宠物？」14Medium#3E4E42@62、
//   提示「老师更换无需扣除250金币」12#8A968C@92、按钮 y=146 h=42（取消 24,146,130x42 / 确定 166,146,130x42）
(async () => {
  const FB = {
    hex(h) { return { r: parseInt(h.slice(1,3),16)/255, g: parseInt(h.slice(3,5),16)/255, b: parseInt(h.slice(5,7),16)/255 }; },
    _fonts: null,
    async fonts() { if (!FB._fonts) FB._fonts = await figma.listAvailableFontsAsync(); return FB._fonts; },
    async pickFont(preferFamily, style) {
      const fonts = await FB.fonts();
      const fams = [...new Set(fonts.map(f => f.fontName.family))];
      let fam = fams.includes(preferFamily) ? preferFamily : (fams.includes("Alibaba PuHuiTi") ? "Alibaba PuHuiTi" : fams[0]);
      const styles = fonts.filter(f => f.fontName.family === fam).map(f => f.fontName.style);
      const st = styles.includes(style) ? style : (styles.includes("Regular") ? "Regular" : styles[0]);
      return { family: fam, style: st };
    },
    async mkText(str, size, style, colorHex, x, y) {
      const fn = await FB.pickFont("Source Han Sans CN", style || "Regular");
      await figma.loadFontAsync({ family: fn.family, style: fn.style });
      const t = figma.createText();
      t.fontName = { family: fn.family, style: fn.style };
      t.characters = str; t.fontSize = size;
      t.fills = [{ type: "SOLID", color: FB.hex(colorHex) }];
      t.x = x; t.y = y;
      return t;
    },
    rect(x, y, w, h, r, fillHex, strokeHex) {
      const n = figma.createRectangle();
      n.x = x; n.y = y; n.resize(w, h); n.cornerRadius = r;
      n.fills = fillHex ? [{ type: "SOLID", color: FB.hex(fillHex) }] : [];
      if (strokeHex) { n.strokes = [{ type: "SOLID", color: FB.hex(strokeHex) }]; n.strokeWeight = 1; }
      return n;
    },
    shadow(n, a, y, r) {
      try { n.effects = [{ type: "DROP_SHADOW", color: { r: 0, g: 0, b: 0, a: a }, offset: { x: 0, y: y }, radius: r, spread: 0, visible: true, blendMode: "NORMAL" }]; } catch (e) {}
    }
  };
  const page = await figma.getNodeByIdAsync("809:2");
  await figma.setCurrentPageAsync(page);
  const listFrame = await figma.getNodeByIdAsync("820:186");
  const f2 = await figma.getNodeByIdAsync("823:285"); // 改成 823:186 即重建确认弹窗
  for (const c of [...f2.children]) c.remove();
  f2.fills = [{ type: "SOLID", color: FB.hex("#1A2A26") }];
  const clone = listFrame.clone(); // 整帧克隆当背景，省去重建几十个节点
  f2.appendChild(clone); clone.x = 0; clone.y = 0; clone.name = "背景/养宠情况列表页";
  const dim = FB.rect(0, 0, 402, 874, 0, null);
  dim.fills = [{ type: "SOLID", color: FB.hex("#000000"), opacity: 0.5 }];
  dim.name = "遮罩/50%"; f2.appendChild(dim);

  const m2 = figma.createFrame();
  m2.name = "弹窗卡片"; m2.resize(340, 384); m2.cornerRadius = 20; // v3 是 440 高、底部留白过大，v4 收紧到 384
  m2.fills = [{ type: "SOLID", color: FB.hex("#FFFFFF") }];
  FB.shadow(m2, 0.3, 8, 24);
  f2.appendChild(m2); m2.x = 31; m2.y = 232;

  async function mtext(parent, str, size, style, color, y, cx) {
    const t = await FB.mkText(str, size, style, color, 0, y);
    parent.appendChild(t); t.x = cx - t.width / 2;
    return t;
  }
  await mtext(m2, "增加萌宠币", 20, "Bold", "#24352B", 26, 170);
  await mtext(m2, "学生：张小明   当前余额：120", 13, "Medium", "#3E4E42", 62, 170);

  const inp = FB.rect(24, 94, 292, 48, 10, "#F7F8F3", "#C9D2C9"); inp.name = "输入框"; m2.appendChild(inp);
  let t = await FB.mkText("请输入增加数量", 14, "Regular", "#A7A5A1", 40, 108); t.name = "输入框/placeholder"; m2.appendChild(t);
  const div = FB.rect(240, 104, 1, 28, 0, "#DFDFDA"); div.name = "输入框/分隔线"; m2.appendChild(div);
  t = await FB.mkText("币", 15, "Medium", "#24352B", 0, 0);
  m2.appendChild(t); t.x = 240 + (76 - t.width) / 2; t.y = 94 + (48 - t.height) / 2; t.name = "输入框/币后缀";

  // 快捷档：正数琥珀三档（参考图取色）、负数中性灰（需求要求 ± 六档，参考图只有正数三档）
  const chips = [
    { label: "+10", x: 24, y: 156, bg: "#EFD9A4", bd: "#E0C48C", fg: "#845A16" },
    { label: "+20", x: 125, y: 156, bg: "#F1CD97", bd: "#E3B87F", fg: "#845A16" },
    { label: "+50", x: 226, y: 156, bg: "#F4BD97", bd: "#E5A87F", fg: "#845A16" },
    { label: "-10", x: 24, y: 196, bg: "#ECEEE8", bd: "#D5DAD0", fg: "#6B7A6E" },
    { label: "-20", x: 125, y: 196, bg: "#ECEEE8", bd: "#D5DAD0", fg: "#6B7A6E" },
    { label: "-50", x: 226, y: 196, bg: "#ECEEE8", bd: "#D5DAD0", fg: "#6B7A6E" }
  ];
  for (const ch of chips) {
    const r = FB.rect(ch.x, ch.y, 90, 34, 10, ch.bg, ch.bd); r.name = "快捷档/" + ch.label; m2.appendChild(r);
    const ct = await FB.mkText(ch.label, 15, "Bold", ch.fg, 0, 0);
    m2.appendChild(ct); ct.x = ch.x + (90 - ct.width) / 2; ct.y = ch.y + (34 - ct.height) / 2; ct.name = "快捷档文字/" + ch.label;
  }
  await mtext(m2, "可输入 -10000 ~ +10000", 11, "Regular", "#8A968C", 238, 170);

  const b1 = FB.rect(24, 314, 130, 46, 23, "#E1E6DD", "#A9BBA9"); b1.name = "按钮/取消底"; m2.appendChild(b1);
  t = await FB.mkText("取消", 16, "Bold", "#33473A", 0, 0);
  m2.appendChild(t); t.x = 24 + (130 - t.width) / 2; t.y = 314 + (46 - t.height) / 2; t.name = "按钮/取消文字";
  const b2 = FB.rect(186, 314, 130, 46, 23, "#2F5D46"); b2.name = "按钮/确认底"; m2.appendChild(b2);
  t = await FB.mkText("确认", 16, "Bold", "#FFFFFF", 0, 0);
  m2.appendChild(t); t.x = 186 + (130 - t.width) / 2; t.y = 314 + (46 - t.height) / 2; t.name = "按钮/确认文字";

  // toast 内嵌于弹窗页、浮在弹窗上方 12px（用户反馈：不要单独一张 toast 页）
  const toast = FB.rect(126, 184, 150, 36, 18, null);
  toast.fills = [{ type: "SOLID", color: FB.hex("#1F1F1F"), opacity: 0.92 }];
  toast.name = "toast/输入值为空底"; f2.appendChild(toast);
  t = await FB.mkText("输入值为空", 13, "Medium", "#FFFFFF", 0, 0);
  f2.appendChild(t); t.x = 126 + (150 - t.width) / 2; t.y = 184 + (36 - t.height) / 2; t.name = "toast/输入值为空文字";
  return "addcoin modal rebuilt";
})()
