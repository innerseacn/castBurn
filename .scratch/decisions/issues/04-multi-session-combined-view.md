# 浏览光盘内容：多 session 一次性显示（先出原型）

Type: prototype
Status: open

## 需求

当前浏览器按 session 切换查看（缺省最新 session，一次只看一棵树）。能否将多个 session 的内容一次性显示出来？

## 原型要回答的设计问题

- 合并树的组织方式：按 session 分组展示，还是扁平合并（同名文件跨 session 冲突怎么呈现）？
- 导出语义：合并视图下导出选中项，导的是各 session 的原始文件吗？
- 多 session / 大树时的加载与展示性能是否可接受？

## 技术前提

- 引擎已有 `DiscReader`（session 清单 + 每 session 目录树、`-load lba` 导出），合并是纯展示层问题，不改读盘管线。

## Comments
