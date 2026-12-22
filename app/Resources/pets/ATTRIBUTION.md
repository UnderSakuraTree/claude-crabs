# 其他 CLI 的吉祥物

`grok.png`、`agy.png`、`codex.png` 由本仓库的 `scripts/make-pets.swift` 画出来，是参考各家图标自己画的形象，不是官方素材。重新生成：

```bash
swift scripts/make-pets.swift app/Resources/pets
```

格式和 Codex 宠物的图集一样：8 列、每格 192x208，9 行依次是 待命 / 往右走 / 往左走 / 挥手 / 跳 / 出错 / 等你 / 干活 / 查看，没用到的格子全透明。

- 本机装了 Codex 的 VS Code / Cursor / Windsurf 插件时，Crabs 会直接读插件自带的官方 Codex 形象来显示。那份素材受 OpenAI 的条款约束，没有收进本仓库；没装插件时用这里的 `codex.png`。
- 想换形象：把同格式的图放到 `~/.claude/crabs/pets/<codex|grok|agy>.png`（或 `.webp`），重启 Crabs。

Codex 是 OpenAI 的产品，Grok 是 xAI 的产品，Antigravity 是 Google 的产品。本项目与它们都没有关联，也未获认可。
