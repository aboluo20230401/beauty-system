# Supabase 免费版初始化与多老板隔离说明

## 架构特点
- **独立命名前缀 `beauty_*`**：所有表（`beauty_shop_profiles`、`beauty_members`、`beauty_ledger_entries`）、触发器与 7 个 RPC 函数均带 `beauty_` 前缀，可安全复用现有 Supabase 项目数据库而绝不干扰同库其他应用。
- **多老板数据强隔离（Multi-Tenant RLS）**：每位老板用自己的邮箱在 App 内点击「新店注册」或「老板登录」进入后，数据库层通过 `owner_id = auth.uid()` 行级安全策略与 RPC 强制隔离，不同门店完全互不可见，且可各自建档相同手机号顾客。

## 1. 执行迁移脚本
1. 在 Supabase Dashboard 左侧打开 **SQL Editor → New query**。
2. 粘贴 [0001_init_barbershop_ledger.sql](./migrations/0001_init_barbershop_ledger.sql) 全文并运行。
3. 确认生成 3 张 `beauty_*` 表与 7 个 `beauty_*` RPC 函数。

## 2. 配置邮箱登录与多老板自助注册
1. 打开 **Authentication → Sign In / Providers → Email**：
   - 开启 **Enable Email provider**
   - 开启 **Allow new users to sign up**（允许其他老板自助注册开通自己的专属账本）
   - 关闭 **Confirm email**（避免免费版每小时 2 封邮件配额限制导致注册受阻）

## 3. 本地注入连接配置并打包
1. 在项目根目录复制模板为 `app/.env.json`（已被 `.gitignore` 忽略，严禁提交到公开仓库）：
   ```bash
   cp app/.env.example app/.env.json
   ```
2. 填入 **Project Settings → API Keys** 中的 `SUPABASE_URL` 与 `SUPABASE_PUBLISHABLE_KEY`。
3. 构建正式云端版 Android APK：
   ```bash
   cd app
   flutter build apk --release --dart-define-from-file=.env.json
   ```

## 4. 配置 GitHub Actions 防 7 天休眠
1. 在 GitHub 仓库打开 **Settings → Secrets and variables → Actions**，新增 `SUPABASE_URL` 与 `SUPABASE_ANON_KEY`。
2. 将 [keepalive.workflow.yml](./keepalive.workflow.yml) 启用为 `.github/workflows/supabase-keepalive.yml`（在 GitHub 网页端新增文件，或本机先执行 `gh auth refresh -s workflow` 后推送），再手动运行一次验证返回 `HTTP 200`。
