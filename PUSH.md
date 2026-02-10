# 推送到新仓库

本地已完成：`git init`、首次提交（25 个文件）。

## 1. 在 GitHub 上新建仓库

1. 打开 https://github.com/new  
2. **Repository name** 填：`LaunchPadX`（或你喜欢的名字）  
3. 选 **Public**，**不要**勾选 “Add a README”  
4. 点 **Create repository**

## 2. 添加远程并推送

在终端进入项目目录后，把 `你的用户名` 换成你的 GitHub 用户名，执行：

```bash
cd "/Users/axion/Library/Mobile Documents/com~apple~CloudDocs/AXION/工作/开发项目/MAC应用桌面/LaunchPadX"

git remote add origin https://github.com/你的用户名/LaunchPadX.git
git branch -M main
git push -u origin main
```

若使用 SSH：

```bash
git remote add origin git@github.com:你的用户名/LaunchPadX.git
git push -u origin main
```

创建好远程仓库后按上面步骤执行即可完成推送。
