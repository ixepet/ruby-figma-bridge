# Case Library

> Phase 12: few-shot cases. Two or three fix examples of the same type (input diff → recipe → result)
> are more effective than long rule lists. Weak models execute strictly by the recipe.

## Case 1: Button label change

**Input (diff attribution):**
```json
{
  "status": "NEEDS_FIX",
  "code": "DIFF_THRESHOLD_EXCEEDED",
  "top_regions": [{
    "bbox": [120, 80, 240, 44],
    "kind": "text",
    "likely_cause": "按钮文案与设计稿不符",
    "suggested_recipe": "set_text"
  }]
}
```

**Output (recipe):**
```json
{
  "schema_version": "1",
  "ops": [
    {"op": "set_text", "target": "按钮/更换底", "value": "更换"}
  ]
}
```

**Execution:**
```bash
figma-bridge write "<url>" --recipe=fix.json --dry_run=true  # preview
figma-bridge write "<url>" --recipe=fix.json --confirm=true   # write
```

**Result:** `status: DONE`, diff re-check `mismatch_pct: 0.3%`.

---

## Case 2: Card background color fix

**Input (diff attribution):**
```json
{
  "top_regions": [{
    "bbox": [20, 200, 362, 164],
    "kind": "color",
    "likely_cause": "卡片背景色偏暗，设计稿为 #F5F1E8",
    "suggested_recipe": "set_fill"
  }]
}
```

**Output (recipe):**
```json
{
  "schema_version": "1",
  "ops": [
    {"op": "set_fill", "target": "卡片/背景", "hex": "#F5F1E8"}
  ]
}
```

**Result:** `status: DONE`, color deviation eliminated.

---

## Case 3: Covering text inside a component instance (trap case)

**Scenario:** Text inside a component instance cannot be modified directly (Figma limitation); a same-color cover plus overlaid text is required.

**Input (diff attribution):**
```json
{
  "top_regions": [{
    "bbox": [84, 12, 55, 26],
    "kind": "text",
    "likely_cause": "组件实例内文字需更新，直接修改会报错",
    "suggested_recipe": "cover_text"
  }]
}
```

**Output (recipe):**
```json
{
  "schema_version": "1",
  "ops": [
    {
      "op": "cover_text",
      "target": "组件实例/旧文案",
      "value": "新文案",
      "bg": "#6DB8B4"
    }
  ]
}
```

**Key point:** `bg` must match the component's background color, otherwise the cover is visibly obvious.

**Result:** `status: DONE`, text updated successfully.

---

# 中文版
# 案例库

> Phase 12：few-shot 案例。给 2-3 个同类型修复示例（输入 diff → recipe → 结果），
> 比长规则有效。弱模型按严格配方执行。

## 案例 1：按钮文案修改

**输入（diff 归因）：**
```json
{
  "status": "NEEDS_FIX",
  "code": "DIFF_THRESHOLD_EXCEEDED",
  "top_regions": [{
    "bbox": [120, 80, 240, 44],
    "kind": "text",
    "likely_cause": "按钮文案与设计稿不符",
    "suggested_recipe": "set_text"
  }]
}
```

**输出（recipe）：**
```json
{
  "schema_version": "1",
  "ops": [
    {"op": "set_text", "target": "按钮/更换底", "value": "更换"}
  ]
}
```

**执行：**
```bash
figma-bridge write "<url>" --recipe=fix.json --dry_run=true  # 预览
figma-bridge write "<url>" --recipe=fix.json --confirm=true   # 写入
```

**结果：** `status: DONE`，diff 复检 `mismatch_pct: 0.3%`。

---

## 案例 2：卡片背景色修正

**输入（diff 归因）：**
```json
{
  "top_regions": [{
    "bbox": [20, 200, 362, 164],
    "kind": "color",
    "likely_cause": "卡片背景色偏暗，设计稿为 #F5F1E8",
    "suggested_recipe": "set_fill"
  }]
}
```

**输出（recipe）：**
```json
{
  "schema_version": "1",
  "ops": [
    {"op": "set_fill", "target": "卡片/背景", "hex": "#F5F1E8"}
  ]
}
```

**结果：** `status: DONE`，色差消除。

---

## 案例 3：组件实例内文字遮盖（陷阱案例）

**场景：** 组件实例内的文字不能直接修改（Figma 限制），需要用同色遮盖+叠字。

**输入（diff 归因）：**
```json
{
  "top_regions": [{
    "bbox": [84, 12, 55, 26],
    "kind": "text",
    "likely_cause": "组件实例内文字需更新，直接修改会报错",
    "suggested_recipe": "cover_text"
  }]
}
```

**输出（recipe）：**
```json
{
  "schema_version": "1",
  "ops": [
    {
      "op": "cover_text",
      "target": "组件实例/旧文案",
      "value": "新文案",
      "bg": "#6DB8B4"
    }
  ]
}
```

**要点：** `bg` 必须与组件背景色一致，否则遮盖痕迹明显。

**结果：** `status: DONE`，文字更新成功。
