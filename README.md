# 美业通 v2.1（beauty-system）

美业数字化与会员管理系统（MVP：**Flutter + Supabase 免费版独立 Android App**）。

## 项目定位与 MVP 路线

面向小微单店美业/理发店「**顾客扫老板个人微信/支付宝收款码付款 + 店员在独立 Android 手机端记账与报号扣款**」的日常经营场景：

- **客户端**：Flutter（Android Release APK 直接安装至老板/店员手机，0 商店年费）
- **后端与数据库**：Supabase 免费版（PostgreSQL + Auth + RLS + ACID RPC 事务函数）
- **资金安全铁律**：
  - 金额一律以整数「分（`BIGINT`）」存储，零浮点误差
  - 流水表 `ledger_entries` 物理不可变（触发器拦截 `UPDATE`/`DELETE`），错账通过红字冲正
  - 每次资金操作绑定前端生成 `request_id`（UUID v4）实现幂等防重 + 行级锁防并发
- **运维兜底**：GitHub Actions 定时保活防 7 天休眠 + App 内一键导出 UTF-8 BOM CSV 备份

## 仓库目录

- `app/` — Flutter Android 客户端源码（支持 Supabase 正式账本与无密钥离线体验模式）
- `supabase/migrations/0001_init_barbershop_ledger.sql` — 正式建表、归一化/不可变触发器、RLS 与 5 个 RPC 函数
- `supabase/README.md` — Supabase 免费版 3 分钟初始化与店员建号指南
- `supabase/keepalive.workflow.yml` — 防免费版 7 天休眠定时心跳工作流模板（复制到 `.github/workflows/supabase-keepalive.yml` 即可启用）
- `docs/research/` — NotebookLM 完整行业与技术调研报告（见 [docs/research/README.md](./docs/research/README.md)）

## 快速启动与打包

1. 按 [supabase/README.md](./supabase/README.md) 创建免费 Supabase 项目并执行 `0001_init_barbershop_ledger.sql`。
2. 复制环境变量模板并填入真实连接参数（`.env.json` 已被 `.gitignore` 忽略，严禁提交）：
   ```bash
   cp app/.env.example app/.env.json
   ```
3. 本地检查与测试：
   ```bash
   cd app
   flutter analyze
   flutter test
   ```
4. 运行与打包正式 Android APK：
   ```bash
   # 连接正式 Supabase 运行 / 打包
   flutter run --dart-define-from-file=.env.json
   flutter build apk --release --dart-define-from-file=.env.json

   # 未配置 Supabase 时可直接打包离线体验版 APK 预览全部交互
   flutter build apk --release
   ```
   输出路径：`app/build/app/outputs/flutter-apk/app-release.apk`（如需更小体积可加 `--split-per-abi`）。
