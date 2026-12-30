# beauty-system（美业会员账本）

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

## 调研与设计文档

完整行业与技术调研资料已归档至 [docs/research/README.md](./docs/research/README.md)：

- [00-独立理发店会员记账App开发文档与SQL脚本.md](./docs/research/00-独立理发店会员记账App开发文档与SQL脚本.md)
- [01-微信小程序纯储值会员系统调研.md](./docs/research/01-微信小程序纯储值会员系统调研.md)
- [02-小微单店轻量化小程序架构调研.md](./docs/research/02-小微单店轻量化小程序架构调研.md)
- [03-中国理发店会员系统深度调研.md](./docs/research/03-中国理发店会员系统深度调研.md)
- [04-Supabase独立App架构调研.md](./docs/research/04-Supabase独立App架构调研.md)
- [05-微信服务号申请与认证费用调研摘要.md](./docs/research/05-微信服务号申请与认证费用调研摘要.md)
- [06-参考来源清单.md](./docs/research/06-参考来源清单.md)

## 目录结构（规划）

- `docs/research/` — NotebookLM 调研报告与参考来源
- `supabase/migrations/` — Supabase PostgreSQL 正式建表、触发器、RLS 与 RPC 迁移脚本
- `app/` — Flutter Android 客户端源码
- `.github/workflows/` — Supabase 免费版保活定时工作流
