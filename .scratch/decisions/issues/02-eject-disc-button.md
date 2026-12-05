# 弹出光盘按钮（先出原型）

Type: prototype
Status: open

## 需求

需要一个按钮弹出光盘。

## 原型要回答的设计问题

- 按钮放哪：主界面 / 光盘浏览器页 / 两处都放？
- 盘处于挂载态时弹出：先自动解挂再弹出，还是提示用户？
- 无盘 / 无光驱时按钮状态：禁用还是隐藏？

## 技术前提

- 引擎可用 `diskutil eject`（读盘路径已在用 diskutil）；GUI 不 import DiscRecording，走引擎值类型 API。
- 原型：`prototype` skill，一次性可跑的 UI 草图验证交互，不落正式代码。

## Comments
