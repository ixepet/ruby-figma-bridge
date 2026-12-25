"use strict";

// Local behavioral harness for JS_KIT. The mock intentionally exposes children
// through a getter only, matching Figma's read-only ChildrenMixin contract.
const fs = require("fs");
let nextId = 1;

class MockNode {
  constructor(type = "FRAME", x = 0, y = 0, width = 100, height = 100, name = "") {
    this.type = type;
    this.id = `${nextId++}:1`;
    this.name = name || this.id;
    this.x = x; this.y = y; this.width = width; this.height = height;
    this.parent = null;
    this._children = [];
    this.layoutMode = "NONE";
    this.layoutPositioning = "AUTO";
    this.primaryAxisSizingMode = "FIXED";
    this.counterAxisSizingMode = "FIXED";
    this.layoutSizingHorizontal = "FIXED";
    this.layoutSizingVertical = "FIXED";
    this.itemSpacing = 0;
    this.paddingTop = 0; this.paddingRight = 0; this.paddingBottom = 0; this.paddingLeft = 0;
    if (type === "TEXT") {
      this.characters = "";
      this.fontName = { family: "OPPO Sans 4.0", style: "Regular" };
      this.fills = [];
      this._segments = null;
    }
  }
  get children() { return this._children.slice(); }
  findAll(callback) {
    const matches = [];
    const walk = node => {
      for (const child of node._children) {
        if (callback(child)) matches.push(child);
        walk(child);
      }
    };
    walk(this);
    return matches;
  }
  getStyledTextSegments() { return this._segments || [{ fontName: this.fontName }]; }
  appendChild(child) { this.insertChild(this._children.length, child); }
  insertChild(index, child) {
    if (child.parent) {
      const siblings = child.parent._children;
      const oldIndex = siblings.indexOf(child);
      if (oldIndex >= 0) siblings.splice(oldIndex, 1);
    }
    child.parent = this;
    this._children.splice(index, 0, child);
  }
  remove() {
    if (this.parent) {
      const siblings = this.parent._children;
      const index = siblings.indexOf(this);
      if (index >= 0) siblings.splice(index, 1);
    }
    this.parent = null;
  }
  resize(width, height) {
    this.width = width; this.height = height;
    this.layoutSizingHorizontal = "FIXED";
    this.layoutSizingVertical = "FIXED";
  }
}

function attach(parent, child) { parent.appendChild(child); return child; }
function page() { return new MockNode("PAGE", 0, 0, 0, 0, "Page"); }
function assert(condition, message) { if (!condition) throw new Error(message); }
function assertThrows(fn, message) {
  let thrown = false;
  try { fn(); } catch (_) { thrown = true; }
  assert(thrown, message);
}
function assertXY(node, x, y, message) {
  assert(Math.abs(node.x - x) < 0.0001 && Math.abs(node.y - y) < 0.0001,
    `${message}: got (${node.x},${node.y}), expected (${x},${y})`);
}

global.figma = {
  createFrame() { return new MockNode("FRAME", 0, 0, 100, 100); },
  createAutoLayout(direction) {
    const node = new MockNode("FRAME", 0, 0, 100, 100);
    node.layoutMode = direction || "HORIZONTAL";
    node.primaryAxisSizingMode = "AUTO";
    node.counterAxisSizingMode = "AUTO";
    return node;
  },
  createRectangle() { return new MockNode("RECTANGLE", 0, 0, 100, 100); },
  createText() { return new MockNode("TEXT", 0, 0, 100, 20); }
};

const source = fs.readFileSync(process.argv[2], "utf8");
eval(`${source}\nglobalThis.FB = FB;\nglobalThis.findNodeByPath = findNodeByPath;\nglobalThis.setTextContent = setTextContent;\nglobalThis.setFillColor = setFillColor;\nglobalThis.coverText = coverText;`);

function testConvertFrameToAutoLayout() {
  const root = page();
  const frame = attach(root, new MockNode("FRAME", 50, 60, 300, 400, "Body"));
  const third = attach(frame, new MockNode("FRAME", 0, 200, 100, 50, "third"));
  const first = attach(frame, new MockNode("FRAME", 0, 0, 100, 50, "first"));
  const second = attach(frame, new MockNode("FRAME", 0, 100, 100, 50, "second"));
  const result = FB.convertFrameToAutoLayout(frame, {
    direction: "VERTICAL", itemSpacing: 10, primarySizing: "FIXED", counterSizing: "FIXED"
  });
  assert(result === frame, "convert must return the converted frame");
  assert(frame.layoutMode === "VERTICAL", "plain FRAME/NONE must actually become VERTICAL");
  assert(frame.itemSpacing === 10, "itemSpacing must be applied");
  assert(frame.primaryAxisSizingMode === "FIXED" && frame.counterAxisSizingMode === "FIXED", "sizing postcondition");
  assert(frame.width === 300 && frame.height === 400, "conversion must preserve explicit frame dimensions");
  assert(frame.children.map(c => c.name).join(",") === "first,second,third", "children must be sorted through insertChild");
  assert(first.parent === frame && second.parent === frame && third.parent === frame, "sorted children must retain parent");
}

function testSetSizing() {
  const root = page();
  const parent = attach(root, new MockNode("FRAME", 0, 0, 300, 300, "Auto"));
  parent.layoutMode = "VERTICAL";
  const text = attach(parent, new MockNode("TEXT", 0, 0, 100, 20, "Text"));
  FB.setSizing(text, "AUTO", "FILL");
  assert(text.layoutSizingHorizontal === "HUG", "legacy AUTO must map to HUG");
  assert(text.layoutSizingVertical === "FILL", "FILL must be applied to an auto-layout child");

  const absolute = attach(parent, new MockNode("TEXT", 0, 0, 100, 20, "Absolute"));
  absolute.layoutPositioning = "ABSOLUTE";
  assertThrows(() => FB.setSizing(absolute, null, "FILL"), "absolute child FILL must be rejected");
  assertThrows(() => FB.setSizing(text, "CENTER", null), "invalid sizing enum must be rejected");

  const plain = attach(root, new MockNode("FRAME", 0, 0, 100, 100, "Plain"));
  FB.setSizing(plain, "FIXED", null);
  assert(plain.layoutSizingHorizontal === "FIXED", "FIXED must work outside auto layout");
  assertThrows(() => FB.setSizing(plain, "HUG", null), "HUG on a plain non-text frame must be rejected");

  const plainText = attach(root, new MockNode("TEXT", 0, 0, 100, 20, "PlainText"));
  assertThrows(() => FB.setSizing(plainText, "AUTO", null), "text HUG under a plain parent must be rejected by the connector guard");
  assertThrows(() => FB.setSizing(text, null, null), "two null sizing axes must not be a silent no-op");
}

function testWrapInFrame() {
  const root = page();
  const parent = attach(root, new MockNode("FRAME", 100, 100, 500, 500, "Parent"));
  const a = attach(parent, new MockNode("FRAME", 20, 30, 50, 50, "A"));
  const b = attach(parent, new MockNode("FRAME", 200, 300, 50, 50, "B"));
  const frame = FB.wrapInFrame([a, b], "Group");
  assert(frame && frame.parent === parent, "wrap must create a child of the shared parent");
  const frameAbs = FB.absOf(frame);
  assertXY(frameAbs, 120, 130, "wrapped frame canvas origin");
  assertXY(a, 0, 0, "first child relative origin");
  assertXY(b, 180, 270, "second child relative origin");
  assertXY(FB.absOf(a), 120, 130, "first child canvas position must be preserved");
  assertXY(FB.absOf(b), 300, 400, "second child canvas position must be preserved");

  const parent2 = attach(root, new MockNode("FRAME", 50, 50, 400, 400, "Parent2"));
  const c = attach(parent2, new MockNode("FRAME", 10, 10, 50, 20, "C"));
  const d = attach(parent2, new MockNode("FRAME", 10, 100, 50, 20, "D"));
  const auto = FB.wrapInFrame([c, d], "AutoGroup", "VERTICAL");
  assert(auto.layoutMode === "VERTICAL", "wrap with layoutMode must convert the new plain frame");
  assert(auto.itemSpacing === 70, `wrap must infer median gap, got ${auto.itemSpacing}`);

  const otherParent = attach(root, new MockNode("FRAME", 0, 0, 100, 100, "Other"));
  const outsider = attach(otherParent, new MockNode("FRAME", 0, 0, 10, 10, "Outsider"));
  assert(FB.wrapInFrame([a, outsider], "Invalid") === null, "different-parent targets must be rejected");
}

function testReparent() {
  const root = page();
  const oldParent = attach(root, new MockNode("FRAME", 0, 0, 300, 300, "Old"));
  const newParent = attach(root, new MockNode("FRAME", 100, 100, 300, 300, "New"));
  const node = attach(oldParent, new MockNode("FRAME", 30, 40, 10, 10, "Node"));
  FB.reparent(node, newParent);
  assertXY(node, -70, -60, "default reparent must preserve canvas position");
  assertXY(FB.absOf(node), 30, 40, "default reparent canvas position");

  FB.reparent(node, newParent, { x: 200, y: 250 });
  assertXY(node, 100, 150, "absolute position must be converted to parent-local coordinates");
  assertXY(FB.absOf(node), 200, 250, "absolute reparent canvas position");

  const auto = attach(root, new MockNode("FRAME", 0, 0, 300, 300, "AutoParent"));
  auto.layoutMode = "VERTICAL";
  attach(auto, new MockNode("FRAME", 0, 0, 10, 10, "Existing"));
  FB.reparent(node, auto, "first");
  assert(auto.children[0] === node, "position=first must use insertChild");
  assert(node.layoutPositioning === "AUTO", "auto-layout reparent must default to flow positioning");
}

function testMoveNode() {
  const root = page();
  const auto = attach(root, new MockNode("FRAME", 50, 60, 300, 300, "Auto"));
  auto.layoutMode = "VERTICAL";
  const child = attach(auto, new MockNode("FRAME", 0, 0, 20, 20, "Child"));
  assertThrows(() => FB.moveNode(child, 10, 20), "direct x/y movement of a flow child must be rejected");

  child.layoutPositioning = "ABSOLUTE";
  FB.moveNode(child, 10, 20);
  assertXY(child, 10, 20, "absolute auto-layout child local delta movement");
  assertXY(FB.absOf(child), 60, 80, "absolute auto-layout child canvas delta movement");

  const plain = attach(root, new MockNode("FRAME", 0, 0, 20, 20, "Plain"));
  FB.moveNode(plain, 30, 40);
  assertXY(plain, 30, 40, "plain frame movement");
}

function testCollectIds() {
  const first = new MockNode("FRAME");
  const second = new MockNode("TEXT");
  const result = FB.collectIds([first, first.id, null], [second, first, second.id]);
  assert(result.createdNodeIds.join(",") === first.id, "created IDs must be extracted from nodes and deduplicated");
  assert(result.mutatedNodeIds.join(",") === [second.id, first.id].join(","), "mutated IDs must retain order and deduplicate");
  const withRemoved = FB.collectIds([first], [second, first], [first.id]);
  assert(withRemoved.createdNodeIds.length === 0, "removed IDs must not remain in createdNodeIds");
  assert(withRemoved.mutatedNodeIds.join(",") === second.id, "removed IDs must not remain in mutatedNodeIds");
  assert(withRemoved.removedNodeIds.join(",") === first.id, "removed IDs must be returned separately");
}

async function assertRejects(promise, message) {
  let thrown = false;
  try { await promise; } catch (_) { thrown = true; }
  assert(thrown, message);
}

async function testRecipeHelpers() {
  const root = page();
  figma.currentPage = root;
  figma.getNodeByIdAsync = async id => {
    if (root.id === id) return root;
    return root.findAll(node => node.id === id)[0] || null;
  };

  const parent = attach(root, new MockNode("FRAME", 0, 0, 300, 300, "Parent"));
  const text = attach(parent, new MockNode("TEXT", 0, 0, 100, 20, "Label"));
  assert(await findNodeByPath(text.id) === text, "helper must resolve a direct node ID");
  assert(await findNodeByPath("Parent/Label") === text, "helper must resolve a hierarchical path");
  assert(await findNodeByPath("Missing") === null, "missing paths must return null");

  const loaded = [];
  figma.loadFontAsync = async font => {
    loaded.push(font.family + "/" + font.style);
    await Promise.resolve();
  };
  text._segments = [
    { fontName: { family: "OPPO Sans 4.0", style: "Regular" } },
    { fontName: { family: "OPPO Sans 4.0", style: "Bold" } }
  ];
  text._characters = "旧";
  let fontsAtAssignment = null;
  Object.defineProperty(text, "characters", {
    configurable: true,
    get() { return this._characters; },
    set(value) {
      fontsAtAssignment = loaded.slice();
      this._characters = value;
    }
  });
  await setTextContent(text, "新\n文本");
  assert(text.characters === "新\n文本", "setTextContent must preserve quotes and newlines");
  assert(fontsAtAssignment.includes("OPPO Sans 4.0/Regular"), "Regular must load before characters changes");
  assert(fontsAtAssignment.includes("OPPO Sans 4.0/Bold"), "Bold must load before characters changes");

  await setFillColor(text, "#00B96B");
  assert(text.fills.length === 1 && text.fills[0].color.g > 0.7, "setFillColor must apply a solid fill");
  await assertRejects(setFillColor(text, "not-a-color"), "invalid fill colors must reject");
  await assertRejects(setTextContent(parent, "invalid"), "setTextContent must reject non-text nodes");

  const originalCoverText = FB.coverText;
  let coverArgs = null;
  FB.coverText = (...args) => { coverArgs = args; return text; };
  const created = [];
  const covered = await coverText(text, "说明", "#FFFFFF", created);
  FB.coverText = originalCoverText;
  assert(covered === text, "coverText must return the FB.coverText result");
  assert(coverArgs[0] === parent && coverArgs[1] === text && coverArgs[2] === "说明" && coverArgs[3] === "#FFFFFF",
    "coverText must forward parent, text, label, and background in the documented order");
  assert(coverArgs[4] === created, "coverText must forward the created-ID collector");
}

async function testCoverTextCreatedIds() {
  const root = page();
  const parent = attach(root, new MockNode("FRAME", 10, 20, 200, 100, "Parent"));
  const text = attach(parent, new MockNode("TEXT", 5, 6, 40, 10, "Label"));
  text.fontSize = 12;
  figma.listAvailableFontsAsync = async () => [
    { fontName: { family: "OPPO Sans 4.0", style: "Regular" } },
    { fontName: { family: "OPPO Sans 4.0", style: "Medium" } }
  ];
  figma.loadFontAsync = async () => {};
  FB._fonts = null;
  const created = [];
  const result = await FB.coverText(parent, text, "新文本", "#FFFFFF", created);
  const background = parent.children.find(node => node.name === "按钮文案遮盖");
  assert(background && result, "coverText must create both background and replacement text");
  assert(created.join(",") === [background.id, result.id].join(","),
    "coverText must collect both created IDs in insertion order");
}

async function testCompiledRecipe(source) {
  const root = page();
  figma.currentPage = root;
  figma.getNodeByIdAsync = async id => {
    if (root.id === id) return root;
    return root.findAll(node => node.id === id)[0] || null;
  };
  figma.loadFontAsync = async () => {};

  const label = attach(root, new MockNode("TEXT", 0, 0, 100, 20, "Label"));
  label.characters = "旧";
  const first = attach(root, new MockNode("FRAME", 0, 0, 50, 50, "A"));
  const second = attach(root, new MockNode("FRAME", 0, 100, 50, 50, "B"));
  const runner = eval(`(async () => {\n${source}\n})`);
  const result = await runner();

  assert(label.characters === "新", "compiled set_text must execute");
  assert(!root.children.includes(label), "compiled remove_node must remove the target");
  assert(result.mutatedNodeIds.join(",") === [first.id, second.id].join(","),
    `removed IDs must be filtered from active mutated IDs: ${JSON.stringify(result)}`);
  assert(result.removedNodeIds.join(",") === label.id, "compiled remove must return removedNodeIds");
  assert(result.createdNodeIds.length === 1, "compiled wrap must return one created ID");
  const group = root.children.find(node => node.name === "Group");
  assert(group && result.createdNodeIds[0] === group.id, "created ID must address the actual new frame");
  assert(first.parent === group && second.parent === group, "compiled wrap must reparent both targets");
}

(async () => {
  testConvertFrameToAutoLayout();
  testSetSizing();
  testWrapInFrame();
  testReparent();
  testMoveNode();
  testCollectIds();
  await testRecipeHelpers();
  await testCoverTextCreatedIds();
  if (process.argv[3]) {
    await testCompiledRecipe(fs.readFileSync(process.argv[3], "utf8"));
    console.log("COMPILED_RECIPE_RUNTIME_OK");
  }
  console.log("JS_KIT_BEHAVIOR_OK");
})().catch(error => {
  console.error(error && error.stack || error);
  process.exit(1);
});
