# Supabase 免费版 3 分钟初始化指南

## 1. 创建项目
1. 登录 [Supabase Dashboard](https://supabase.com/dashboard)，点击 **New project**。
2. Region 优先选择 **Northeast Asia (Tokyo)** 或 **Southeast Asia (Singapore)**（中国大陆延迟较低）。
3. 记住数据库密码（用于后期 `pg_dump` 备份）。

## 2. 执行建表与 RPC 迁移脚本
1. 在左侧菜单打开 **SQL Editor** → **New query**。
2. 复制 [0001_init_barbershop_ledger.sql](./migrations/0001_init_barbershop_ledger.sql) 全文粘贴并点击 **Run**。
3. 确认返回 `Success. No rows returned`，并在左侧 **Table Editor** 中可以看到 `members` 和 `ledger_entries` 两张表。

## 3. 关闭公开注册并预建店员账号
1. 打开 **Authentication** → **Providers** → **Email**：关闭 **Confirm email**（仅内部账号使用），在 **Authentication → Sign In / Up** 中关闭 **Allow new users to sign up**，防止外人自行注册。
2. 打开 **Authentication** → **Users** → **Add user → Create new user**：为老板和店员创建邮箱 + 密码登录账号（勾选 Auto Confirm User）。

## 4. 获取连接密钥与本地运行
1. 打开 **Project Settings → API**（或 **API Keys**），复制：
   - **Project URL**（形如 `https://xxxx.supabase.co`）
   - **anon / publishable key**
2. 复制 `app/.env.example` 为 `app/.env.json`（已被 `.gitignore` 忽略，严禁提交到公开仓库），填入上述两个值。
3. 构建或调试时通过 `--dart-define-from-file=.env.json` 传入配置：
   ```bash
   cd app
   flutter run --dart-define-from-file=.env.json
   flutter build apk --release --dart-define-from-file=.env.json
   ```

## 5. 配置 GitHub Actions 防 7 天休眠
1. 在 GitHub 仓库打开 **Settings → Secrets and variables → Actions → New repository secret**。
2. 新增两个 Secrets：
   - `SUPABASE_URL`：你的 Project URL（末尾不带 `/`）
   - `SUPABASE_ANON_KEY`：你的 anon / publishable key
3. 将 [keepalive.workflow.yml](./keepalive.workflow.yml) 启用为 `.github/workflows/supabase-keepalive.yml`（在 GitHub 网页端新增文件，或本机先执行 `gh auth refresh -s workflow` 后提交推送）。
4. 打开 **Actions → Supabase Keepalive → Run workflow** 手动触发一次，验证绿色通过即可。
