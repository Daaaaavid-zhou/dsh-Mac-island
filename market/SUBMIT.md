# 提交到 DSH Market

插件目录来自 `awesome-dsh-plugin/awesome-dsh-plugin` 仓库，上架是向它提一个插件 YAML，不是发 npm。

## 前置条件

- [ ] 公开仓库 `Daaaaavid-zhou/dsh-Mac-island` 已创建，根目录就是本包（含 `package.json`、`cordis.patch.yml`、`vendor/`）
- [ ] 仓库满 1 天（CI 检查创建时间）
- [ ] 仓库 topic 加 `dsh-plugin`
- [ ] npm 包 `dsh-mac-island` 已发布（市场索引读 npm 版本）

## 1. 创建并推送仓库

```bash
cd island-harness
git init -b main
git add .
git commit -m "feat: dsh-Mac-island 0.1.0"
git remote add origin git@github.com:Daaaaavid-zhou/dsh-Mac-island.git
git push -u origin main
```

## 2. 发布 npm 包

```bash
npm login
npm publish
```

## 3. 提 PR

1. Fork `awesome-dsh-plugin/awesome-dsh-plugin`
2. 新建 `data/plugins/Daaaaavid-zhou__dsh-Mac-island.yml`，内容见本目录同名文件
3. PR 标题 `Add dsh-Mac-island`，正文用 `PR_BODY.md`
4. 按 CI 提示修正

## 字段检查

- 文件名：`<owner>__<repo>.yml`
- `name`：`Daaaaavid-zhou/dsh-Mac-island`
- `category`：`tools`
- `description.en`：单行、句号结尾
- `icon`：`https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/icon-180.png`
