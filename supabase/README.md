# Supabase 免费版初始化、安全自部署与多老板隔离指南

## 开源安全原则（严禁泄露任何账号与密钥）
- **零硬编码凭证**：仓库中所有 SQL 迁移脚本与 Flutter 代码均不包含任何真实邮箱、手机号、密码、Supabase 项目地址或密钥。
- **本地配置文件全部被 `.gitignore` 忽略**：
  - `app/.env.json`（仅存放你自己的 `SUPABASE_URL` 与客户端 `SUPABASE_PUBLISHABLE_KEY`）
  - `supabase/*.local.sql`（你本地填写了真实管理员账号的超管引导脚本）
- **密码安全**：所有账号密码由 Supabase Auth 单向 bcrypt 加密存储；后台「找回密码」仅支持核验身份后重置为一次性 8 位随机临时密码，并在下次登录强制修改新密码。

## 1. 按顺序执行数据库迁移脚本
在你的 Supabase Dashboard 左侧打开 **SQL Editor → New query**，按顺序执行 `supabase/migrations/` 下全部脚本（单个脚本超过 ~15KB 时可按注释分节执行）：
1. [0001_init_barbershop_ledger.sql](./migrations/0001_init_barbershop_ledger.sql) — 基础账本表、不可变触发器与多老板 RLS 隔离
2. [0002_staff_and_security.sql](./migrations/0002_staff_and_security.sql) — 6 位邀请码审批、员工最小权限、单笔限额与离职秒级移除
3. [0003_commercial_saas_v2.sql](./migrations/0003_commercial_saas_v2.sql) — 商业收费授权、激活卡密、手机号目录、分层找回密码与平台超管接口
4. [0004_member_history_for_staff.sql](./migrations/0004_member_history_for_staff.sql) — 收银查卡点击单客直查完整消费与充值明细

## 2. 配置邮箱登录引擎（驱动手机号登录，零短信费）
1. 打开 **Authentication → Sign In / Providers → Email**：
   - 开启 **Enable Email provider**
   - 开启 **Allow new users to sign up**
   - 关闭 **Confirm email**（手机号注册映射为内部唯一标识 `<11位手机号>@phone.meiyetong.local`，无需发验证邮件）

## 3. 授予首个「平台超级管理员」权限（不进 Git）
1. 先在「美业通」App 内用你自己的手机号（或邮箱）注册一个账号。
2. 打开 [bootstrap_admin.example.sql](./bootstrap_admin.example.sql)，复制内容到 Supabase SQL Editor，将 `<YOUR_ADMIN_ACCOUNT>` 替换为你刚注册的账号后运行一次。
3. 重新打开 App，顶部即出现仅超管可见的 **「平台超管后台」盾牌图标**，可在「客服配置」中在线填写你的客服微信号与收费套餐说明。

## 4. 本地注入连接配置并打包 Android APK
```bash
cp app/.env.example app/.env.json
# 编辑 app/.env.json 填入你自己的 SUPABASE_URL 与 SUPABASE_PUBLISHABLE_KEY（切勿提交）
cd app
flutter build apk --release --dart-define-from-file=.env.json
```

## 5. 配置 GitHub Actions 防 7 天休眠
1. 在 GitHub 仓库打开 **Settings → Secrets and variables → Actions**，新增 `SUPABASE_URL` 与 `SUPABASE_ANON_KEY`。
2. 将 [keepalive.workflow.yml](./keepalive.workflow.yml) 启用为 `.github/workflows/supabase-keepalive.yml`（在 GitHub 网页端新增或本机 `gh auth refresh -s workflow` 后提交），手动运行一次验证返回 `HTTP 200`。
