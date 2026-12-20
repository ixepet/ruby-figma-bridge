// v4 深色列表页重建脚本（820:186）——最终版，含全部修正，可重复执行（先清空再建）
// 通过 use_figma 执行；FB 辅助函数与 lib/js_kit.rb 同源
// 最终宠物参数：狐 162@67,21 / 龙 150@73,12 / 马 153@105,28 / 狗 105@95,57（按可见大小归一化、底部对齐、避开宠物名）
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
    async cloneOf(id) { try { const n = await figma.getNodeByIdAsync(id); return n ? n.clone() : null; } catch(e) { return null; } },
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
  const frame = await figma.getNodeByIdAsync("820:186");
  for (const c of [...frame.children]) c.remove();
  frame.fills = [{ type: "SOLID", color: FB.hex("#1A2A26") }];

  // 深色山水背景（克隆自更换页 824:187）
  const bg = await FB.cloneOf("824:187");
  if (bg) { frame.appendChild(bg); bg.x = -575.888916015625; bg.y = 0; bg.name = "00_背景/山海纹理(深色)"; }

  // 白色导航栏（贴参考图：状态栏+标题栏为白色，文字深色）
  const nav = FB.rect(0, 0, 402, 88, 0, "#FFFFFF"); nav.name = "01_顶部/白色导航栏"; frame.appendChild(nav);
  const navLine = FB.rect(0, 88, 402, 1, 0, "#E3E6DF"); navLine.name = "01_顶部/分隔线"; frame.appendChild(navLine);
  let t = await FB.mkText("16:12", 12, "Medium", "#1F2A24", 24, 12); t.name = "status/16:12"; frame.appendChild(t);
  t = await FB.mkText("5G", 11, "Medium", "#1F2A24", 326, 14); t.name = "status/5G"; frame.appendChild(t);
  const bat = FB.rect(352, 15, 22, 11, 3, null, "#1F2A24"); bat.name = "status/电池框"; frame.appendChild(bat);
  const batIn = FB.rect(354, 17, 14, 7, 2, "#1F2A24"); batIn.name = "status/电池芯"; frame.appendChild(batIn);
  t = await FB.mkText("‹", 22, "Regular", "#1F2A24", 16, 46); t.name = "nav/返回箭头"; frame.appendChild(t);
  t = await FB.mkText("养宠情况", 17, "Bold", "#1F2A24", 0, 50); t.x = (402 - t.width) / 2; t.name = "nav/标题"; frame.appendChild(t);
  t = await FB.mkText("101班 ▾", 13, "Medium", "#1F2A24", 0, 54); t.x = 402 - 16 - t.width; t.name = "nav/班级选择"; frame.appendChild(t);

  // pet: [节点尺寸, x, y]——按各图片内部留白归一化可见大小，底部对齐卡片底边，顶部避开宠物名
  const students = [
    { name: "张小明", pet: "RENO", lv: "Lv.3", coin: "120", img: "647:456", hue: "#4A6B5F", surname: "张", ps: 162, px: 67, py: 21 },
    { name: "李小红", pet: "谛听", lv: "Lv.2", coin: "86", img: "36:352", hue: "#7A5A6B", surname: "李", ps: 150, px: 73, py: 12 },
    { name: "王小刚", pet: "焱虎", lv: "Lv.5", coin: "203", img: "36:312", hue: "#6B5A3F", surname: "王", ps: 153, px: 105, py: 28 },
    { name: "赵小美", pet: "铠犬", lv: "Lv.1", coin: "45", img: "36:257", hue: "#45566B", surname: "赵", ps: 105, px: 95, py: 57 }
  ];
  const cardY = [110, 284, 458, 632];
  for (let i = 0; i < 4; i++) {
    const s = students[i];
    const card = figma.createFrame();
    card.name = "学生卡片/" + s.name + "-" + s.pet;
    card.resize(362, 164); card.cornerRadius = 16;
    card.fills = [{ type: "SOLID", color: FB.hex("#22332F"), opacity: 0.88 }];
    card.strokes = [{ type: "SOLID", color: FB.hex("#4A615A"), opacity: 0.5 }];
    card.strokeWeight = 1;
    FB.shadow(card, 0.25, 4, 16);
    frame.appendChild(card); card.x = 20; card.y = cardY[i];

    const av = figma.createEllipse(); av.resize(52, 52);
    av.fills = [{ type: "SOLID", color: FB.hex(s.hue) }];
    av.strokes = [{ type: "SOLID", color: FB.hex("#FFFFFF") }]; av.strokeWeight = 2.5;
    card.appendChild(av); av.x = 14; av.y = 14; av.name = "头像底";
    let st = await FB.mkText(s.surname, 20, "Bold", "#FFFFFF", 0, 0);
    card.appendChild(st); st.x = 14 + (52 - st.width) / 2; st.y = 14 + (52 - st.height) / 2; st.name = "头像姓氏";
    st = await FB.mkText(s.name, 13, "Bold", "#DEE1D6", 0, 0);
    card.appendChild(st); st.x = 14 + (52 - st.width) / 2; st.y = 72; st.name = "学生姓名";

    const dia = FB.rect(296, 18, 16, 16, 3, "#60A695"); dia.rotation = 45; dia.name = "等级菱形徽章"; card.appendChild(dia);
    st = await FB.mkText("★", 9, "Bold", "#F8CB79", 0, 0);
    card.appendChild(st); st.x = 304 - st.width / 2; st.y = 26 - st.height / 2 - 5; st.name = "徽章星星"; // 文字基线偏下，实测上移5px才居中
    st = await FB.mkText(s.lv, 12, "Medium", "#C9D4CC", 0, 0);
    card.appendChild(st); st.x = 348 - st.width; st.y = 20; st.name = "等级文字";

    const pet = await FB.cloneOf(s.img);
    if (pet) { card.appendChild(pet); pet.resize(s.ps, s.ps); pet.x = s.px; pet.y = s.py; pet.name = "宠物立绘"; }
    st = await FB.mkText(s.pet, 19, "Bold", "#A5D9CB", 84, 12); st.name = "宠物名"; card.appendChild(st); // 名字后挂→z序在宠物图之上

    st = await FB.mkText(s.coin, 19, "Bold", "#F8CB79", 0, 0);
    card.appendChild(st); st.x = 346 - st.width; st.y = 80; st.name = "萌宠币数量";
    const coinIcon = await FB.cloneOf("461:404");
    if (coinIcon) { card.appendChild(coinIcon); coinIcon.resize(24, 24); coinIcon.x = st.x - 30; coinIcon.y = 82; coinIcon.name = "金币图标"; }

    const b1 = FB.rect(164, 122, 72, 30, 15, "#30433E", "#6B807A"); b1.name = "按钮/更换底"; card.appendChild(b1);
    st = await FB.mkText("更换", 13, "Medium", "#FFFFFF", 0, 0);
    card.appendChild(st); st.x = 164 + (72 - st.width) / 2; st.y = 122 + (30 - st.height) / 2; st.name = "按钮/更换文字";

    const b2 = FB.rect(244, 122, 106, 30, 15, "#2C6963"); b2.name = "按钮/萌宠币底"; card.appendChild(b2);
    const label = await FB.mkText("萌宠币", 13, "Bold", "#FFFFFF", 0, 0);
    const grpW = 13 + 4 + label.width;
    const gx = 244 + (106 - grpW) / 2;
    const plus = figma.createEllipse(); plus.resize(13, 13);
    plus.fills = []; plus.strokes = [{ type: "SOLID", color: FB.hex("#FFFFFF") }]; plus.strokeWeight = 1.2;
    card.appendChild(plus); plus.x = gx; plus.y = 122 + (30 - 13) / 2; plus.name = "按钮/加号圆圈";
    st = await FB.mkText("+", 11, "Medium", "#FFFFFF", 0, 0);
    card.appendChild(st); st.x = gx + (13 - st.width) / 2; st.y = plus.y + (13 - st.height) / 2; st.name = "按钮/加号";
    card.appendChild(label); label.x = gx + 17; label.y = 122 + (30 - label.height) / 2; label.name = "按钮/萌宠币文字";
  }
  return "list rebuilt ok, children=" + frame.children.length;
})()
