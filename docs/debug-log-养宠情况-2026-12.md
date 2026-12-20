# Debug Log：为「星萌宠-cws」新增「养宠情况」设计（2026-12-20 实测）

目标文件：`vHbPOtgfVGZVSShzW8U6pk`（https://www.figma.com/design/vHbPOtgfVGZVSShzW8U6pk/星萌宠-cws-）
目标：在文件内新增「养宠情况」功能设计（入口/列表/更换/确认弹窗/加币弹窗/toast），全部复用文件内原素材。
环境约束：`run_typescript` 每次调用 60s budget；`use_figma` 返回值上限 64000 字节；connector session `80b7ac60-6eea-4936-9bd8-e90abc0a7b43`。

---

## 阶段 0：文件摸底（只读）

1. `create_session` → sessionId `80b7ac60-6eea-4936-9bd8-e90abc0a7b43`。
2. `get_metadata` 不带 nodeId → 8 个页面：cover `661:417`、`36:166` 01_宠物领养、`160:166` 02_养成背包、`160:167` 03_商城、`160:168` 04_视觉素材、`154:172` 05_设计系统、`168:3` 06_组件库、`460:396` 07_开发切图。
3. 逐页 `get_metadata` 拿顶层 frame。**踩坑**：一次循环 7 个页面的 get_metadata 超过 60s budget（`ProgramBudgetExceeded`，前 6 个完成、第 7 个未执行）→ 结论：每次 run_typescript 控制在 ≤5 个远程调用，分批跑。
4. `get_screenshot`（maxDimension 480, enableBase64Response=true）目检了 cover `666:2`、详情页 `36:167`、列表页 `36:280` → 确认视觉风格（深墨绿 + 青绿 + 国风插画）。

## 阶段 1：素材盘点

- `get_libraries` → 文件订阅了 Icon library-图标库 `lk-79797a…`；`search_design_system` 多轮批量查组件（按钮/弹窗/输入框/头像/金币…），命中少（多数组件在文件内未发布成库，只能按实例找）。
- `get_variable_defs(154:173)` → 星动力UI token 全量：`brand-forest #466f58`、`forest-deep #183726`、`accent-teal #6db8b4`、`teal-bright #7adbd5`、`surface-parchment #ffeecb`、`text-primary #1f1307`、`danger #ff2d0d`、`border #d9d9d9`、spacing 4/8/12/16/24/32/48/64、radius 4–9999、字体阶梯 Source Han Sans CN（Display48Heavy/Heading24Bold/Title20Bold/Body16/BodySmall14/Caption12）。
- `use_figma` 只读扫描定位可 clone 节点：
  - 宠物立绘：`36:213` 宠物立绘/角色主体 393×393；`36:257` 狗神兽学步幼兽 393×393；更换页卡片内实例子节点 `I810:23;303:978` 等名 `Image / 宠物立绘` 140×140。
  - 金币：`387:7277` 星币余额 frame 109×28（底 #ffeecb 圆角14 + `387:7278` 金币图标 20×20 IMAGE + 余额文字 #9b782a + 币 #8190aa）。
  - 按钮：`36:262` 操作区/主按钮-立即领养（pill #6db8b4 r=70 + 白字）；组件库 `206:133` Pet/Action Button/Mobile（实例 175×72）。
  - 等级图标：`36:205` 26×26 IMAGE；弹窗装饰：`36:269` 407×685 IMAGE；确认弹窗结构：`36:268` 弹窗/确认领养内容（标题/提示/辅助说明/按钮）。
  - 背景：`305:3` 00_背景/沿用原稿山海纹理 1553×874。
  - **素材挑选踩坑**：`36:251/252/254`、`huaban-*` 系列、`810:9/810:11` 渲染出来是半透明波纹/白色球，**不是宠物图** → 最终宠物图全部从卡片实例子节点（`Image / 宠物立绘`）clone。

## 阶段 2：搭建列表页（809:3）——三次失败 + 修复

### 失败 1：字体加载报错
- 现象：`Error: The font "Source Han Sans CN Medium" could not be loaded. The font family "Source Han Sans CN" does not exist.`（debugUuid a0228c4e…），`safeToRetryWithoutCanvasRead: true`。
- 排查：`listAvailableFontsAsync` 全量返回 84240 字节 → `use_figma` 返回超 64000 上限报错；改返回去重 family 后发现 1942 个 family 里**没有 Source Han Sans CN**（它只存在于文件的 text styles 引用中，本环境未安装字体文件）。
- 结论：新建文字统一用 **Alibaba PuHuiTi**（styles: Regular/Medium/Bold/Heavy/Light）；官方 skill 也规定先 listAvailableFontsAsync、不要猜 style 名。

### 失败 2：SyntaxError expecting ','（PLUGIN_0_SOURCE:93）
- 原因：在 `chips.forEach((c,i) => { … await mkText … })` 的**非 async 箭头**里用了 `await`。
- 修复：改成 `for (let i…) for…of` 循环。

### 失败 3：SyntaxError unexpected end of string（PLUGIN_0_SOURCE:119）
- 原因：run_typescript 外层模板字符串把内层 JS 的 `"\n"` 提前转义成真实换行，打断字符串字面量。
- 修复：内层用 `String.fromCharCode(10)` 代替 `"\n"`。

### 成功：页面 + 列表页建成
- 新建 page `809:2`「08_养宠情况（新增）」；frame `809:3` 402×874；卡片 `809:26/43/60/77`。克隆 bg `305:3`（resize + FILL + opacity 0.55）、宠物立绘、金币组件（改余额数字）、等级图标；按钮用 token 手搓 pill（更换=白描边， +萌宠币=#6db8b4 实心）。

## 阶段 3：更换选择页 + 入口

- 克隆整个 `305:2` → `810:2`，标题文字改为「更换宠物」（fontSize≥17 含“领养”的 TEXT 改写成功 1 处）。
- **失败 4**：按钮文案「立即领养」→「选择」改不动（changedBtns=0）。原因：按钮文字用 Source Han Sans CN，`loadFontAsync` 失败被静默 catch。
- **失败 5**：`t.remove()` → `Error: in remove: Removing this node is not allowed`（文字在组件实例内）。
- **失败 6**：`parent.appendChild` → `Cannot move node. New parent is an instance or is inside of an instance`。
- 修复方案：**不删不改实例内文字**，在顶层 frame 上用绝对坐标画「同色遮盖块 + 新文字」盖住旧文案 → 11 个按钮成功显示「选择」（`按钮文案遮盖` rect + TEXT「选择」）。
- 入口卡片 `810:235`：白卡 + 文字 + 克隆 `36:253` 做菜单图标（后来渲染太浅，换成 `36:257` 彩色狗立绘）。

## 阶段 4：弹窗 ×3 + toast + 备注

- `813:186` 确认更换弹窗、`813:287` 增加萌宠币弹窗（输入框+币后缀+6 快捷档+取消/确认+规则备注）、`813:402` toast「输入值为空」、`813:496` 需求备注 text。
- **失败 7（系统性）**：截图发现弹窗/卡片内容整体错位 —— 给子节点设的是**绝对坐标**，但父 frame 本身有偏移（x=1320/1760/2200/880），渲染时双重偏移。
- 修复脚本：`child.x -= absX(parent)` 递归校正（absPos 沿 parent 链累加），共修 **153 个子节点**；选择页的遮盖文字单独按 `sel.x` 校正。结论：**挂到非 (0,0) 父节点时子节点必须用相对坐标**，否则一律先按绝对坐标校正。

## 阶段 5：验证与存档

- 6 个 frame 全部 `get_screenshot`（base64 内联）目检通过；列表页最终版 4 卡片均为真实宠物立绘。
- `save_file_version` 两次：`2434978094410110784`、`2434982656221301815`（最后一次修的是卡片3/4宠物图）。
- `get_design_context(809:3, skillNames="figma-design-to-code")` → 388KB 开发 brief（含全部 asset 临时 URL，交付前须用 download_assets 落地替换）。
- `get_variable_defs(809:3)` → 新页面绑定了 `profile-coin #9b782a`、`profile-muted #8190aa`、`surface-parchment`、`Pet/Profile/Caption` 等 token。

---

## 当前已知问题（用户反馈「细节不太行」，待下一轮修）

1. **字体不一致**：页面上原有文字是 Source Han Sans CN，新增文字是 Alibaba PuHuiTi → 视觉割裂（需等环境装好思源黑体，或全量替换）。
2. **入口菜单项画布观感差**：frame 底 #f7f7f5 几乎与页面白底融为一体，初版截图看起来「空白」；图标经历 36:253（太浅）→ 36:257 两轮替换。
3. **列表页细节毛糙**：
   - 状态栏是手画的近似（16:12 / 5G / 电池矩形），不精致；
   - 头像是灰圆+白剪影占位，未用星动力真实头像占位样式；
   - 按钮文字靠手工估算居中（`t.x = x + (w - t.width)/2` 近似），不同字号会有偏差；
   - 金币组件整体缩放 96×25，内部文字可能溢出/未重排；
   - 卡片高度 184、间距 12 是拍脑袋的，未严格贴合 4/8/12/16 spacing token 网格；
   - 第 3/4 卡片宠物图经历三轮替换（波纹 → 白球 → 真宠物），说明素材筛选只靠截图目检效率低。
4. **弹窗细节**：确认弹窗顶部装饰图（`36:269` 缩放后）渲染成一块绿色色板，观感生硬；弹窗宽 320 高 230 的比例、按钮间距未对齐 token；加币弹窗的规则备注直接堆在弹窗内（11px 灰字），应放到页面备注而非弹窗里。
5. **更换页残留**：克隆自 `305:2`，底部导航「返回/关闭」、卡片里「宠物详情」按钮、滚动提示等原列表页元素未按新需求清理；按钮文案是「遮盖+叠字」糊上去的，底色采样不准时会露馅。
6. **遮罩透明度** 0.55 是拍脑袋的；toast 位置 417 是屏幕中点估算。
7. **设计系统绑定不完整**：颜色用的是 hex 硬编码，没有真正 `setBoundVariable` 到 `--pet-color-*` 变量 → 换肤/暗色模式时不会跟随。
8. **资产未落地**：brief 里全是 `figma.com/api/mcp/asset/...` 临时 URL，尚未 `download_assets` 到本地项目目录。

## 可复用的修复手法（下一轮直接用）

- 只读扫描模板：`findAll(n => n.fills.some(f => f.type==="IMAGE"))` 列素材；按 name/type 精确定位可 clone 节点。
- 坐标校正模板：`absOf(n)` 沿 parent 链累加 → `child.x -= absOf(parent).x`。
- 实例内文字：遮盖块（采样父链 SOLID 填充色）+ 顶层叠新文字，不用 remove/appendChild。
- 新建文字：font = Alibaba PuHuiTi；`\n` 用 `String.fromCharCode(10)`；远程调用每批 ≤5 个（60s budget）。
- 验收：每个 frame 一张 base64 截图目检 + `save_file_version` 留痕。
