# 研究报告：基于 Supabase 免费版 + 独立 App 的理发店“外部扫码收款+记账”会员系统调研与架构设计

> 来源：NotebookLM 笔记本《美业数字化与会员管理系统选型指南》→ 来源（Deep Research 报告 4）
> 归档日期：2026-12-30

**来源指南摘要：**
该研究报告详细阐述了一种基于 Supabase 免费版与独立手机 App 构建的理发店会员记账系统架构方案，旨在为小型店铺提供一套极低成本且功能完善的数字化管理工具。文章的核心业务逻辑围绕外部扫码收款与手动录入展开，通过 Flutter 跨平台开发工具和强大的数据库函数，实现了会员充值、消费扣款以及严谨的错账冲正闭环。为了确保免费系统的稳定运行，方案不仅创新性地利用 GitHub Actions 定时机制防止数据库休眠，还通过 PostgreSQL 的 RPC 事务与唯一约束保障了资金流动的绝对安全与防重机制。

**标签：** `Supabase 免费配额` | `移动端选型建议` | `记账系统架构` | `会员充值扣款` | `数据库与事务`

---

本报告针对“Supabase 免费计划 + 独立手机 App（Android/iOS）+ 扫老板个人微信/支付宝收款后手动录入充值 + 报号扣款”的新方案进行深度调研，汇总了 11 篇开源项目、官方技术文档与实战评测，并给出可直接落地的系统重构方案。

## 行业与技术可行性评估 (4)

| # | 标题 | 来源 | 日期 |
| --- | --- | --- | --- |
| 1 | Supabase Free Tier in 2026: The Real Limits, the 7-Day Pause, and When to Pay | ExpressTech | 2026-12 |
| 2 | Supabase Free Tier: Every Limit in Numbers, the 7-Day Pause, and 3.7 Million Rows in 500 MB | Fastero | 2026-12 |
| 3 | Supabase Free Tier Will Pause Your App. Here's the GitHub Actions Fix | Level Up Coding | 2026 |
| 4 | Supabase 太贵？2025年8月最强平替——腾讯云开发CloudBase全解析 | 腾讯云开发者社区 | 2025-08 |

1. 实测 2026 年 Supabase 免费版配额：500MB PostgreSQL 数据库、50,000 月活用户、5GB 流量、2 个免费项目；但存在“连续 7 天无数据库查询自动休眠暂停”及“无自动备份”两大运维风险。
2. 实测 500MB Postgres 空间可容纳约 370 万行标准 10 列订单流水，单店理发店使用数十年也不会触发容量上限。
3. 针对免费版 7 天无活动休眠机制，行业成熟做法是利用 GitHub Actions 定时任务（Cron）每周两次发起轻量级 REST 查询保持数据库活跃。
4. 指出海外 Supabase 节点在中国大陆访问普遍存在 >200ms 延迟及偶发网络波动，国内项目若遇连接不稳定可考虑国内替代品（如 MemFire Cloud 等国内兼容服务）或中转代理。

## GitHub 成熟开源案例与技术文档 (7)

| # | 项目 / 文档名称 | 来源 | 类型 |
| --- | --- | --- | --- |
| 1 | z272065/barbershop-ledger：真实营业20年县城理发店储值会员账本 | GitHub | 开源实战项目 |
| 2 | danlim26/stampee：基于 Supabase 的开源单店数字会员卡平台 | DEV Community / GitHub | 开源单店系统 |
| 3 | leogsantos5/KillyBarbershop：基于 Supabase + RLS 的理发店管理系统 | GitHub | 开源理发店项目 |
| 4 | medsalime66-dev/miqass：基于 Supabase + Postgres 函数的理发店实时队列 | GitHub | 开源理发店项目 |
| 5 | zhaojiannet/QingSi：开源美业通用单店会员管理系统 | GitHub | 开源美业项目 |
| 6 | supabase/supabase-flutter：Supabase 官方 Flutter 客户端库 | GitHub | 官方移动端 SDK |
| 7 | Database transactions in Supabase (PostgreSQL RPC) | Dinesh S | 技术架构指南 |

1. 最贴合本需求的真实案例：作者为其母亲经营了 20 年的县城理发店开发并上线，替换了使用 13 年的旧单机软件。核心设计完全一致：绕开线上支付，支持手机尾号/姓名查卡、充值、消费、红字冲正（错账不删改，只追加反向流水）、退卡清零，数据库触发器拦截负数消费等异常，并通过 `request_id` 防止双击重复扣款。
2. 开源单店数字会员平台，采用 Supabase（Auth + Postgres + RPC + RLS）单店模式，无多租户冗余，专为理发店、咖啡馆等小店设计。
3. 验证了在 Supabase 中通过 JWT 与 RLS（行级安全策略）实现老板与店员角色隔离的完整做法。
4. 展示在 Supabase 中把核心业务规则下沉到 PostgreSQL 数据库函数与触发器中执行的工程模式。
5. 开源美业单店会员与收银系统，其“交易撤销日志（记录余额还原快照与操作人）”可直接复用于手动录入纠错场景。
6. Supabase 官方维护的 Flutter SDK（v3），支持一套代码同时打包 Android 与 iOS 原生 App。
7. 说明 Supabase 客户端库不支持直接发起跨请求事务，充值/扣款/冲正必须封装为 PostgreSQL RPC 函数，由 PostgREST 在单个 ACID 事务中执行。

## 重新设计方案：Supabase 免费版 + 独立 App 架构要点

### 1. 移动端选型（极致降本）
- **推荐 Flutter + `supabase_flutter`**：一套代码可同时编译 Android APK 和 iOS App。
- **实操省钱建议**：如果 App 只装在老板和店员的手机上操作（顾客不装 App，只扫店里贴的微信/支付宝个人收款码付款并口头报手机号），**强烈建议仅打包 Android APK 直接安装到店员手机**，可完全省去苹果开发者账号每年 99 美元（约 720 元人民币）的费用及 App Store 审核。

### 2. “外部扫码收款 + App 手动录入”业务流程闭环
- **充值流程**：顾客扫柜台上的老板个人微信/支付宝收款码转账（配合微信“收款小账本”或支付宝语音播报确认到账金额） → 老板/店员在 App 中通过手机号/后4位找到顾客（或新建会员） → 输入充值金额 → 点击“确认充值”并弹出大字二次确认框 → 调用 Supabase RPC 写入流水并增加余额。
- **消费流程**：理发完成 → 顾客报手机号或后4位 → App 列出匹配姓名、脱敏手机号与当前余额 → 点选顾客并输入消费金额 → 调用 Supabase RPC 原子扣减余额并写入流水 → 页面大字展示“本次扣款 & 剩余余额”，可直接给顾客看一眼。
- **错账纠偏（红字冲正）**：手动输入难免输错（如 100 输成 1000），严禁直接修改或删除历史记录。参考 barbershop-ledger 做法，提供“撤销/冲正”按钮，自动生成一条金额相反的红字流水冲平错账，再重新录入正确金额，保证账本永久可对账。

### 3. Supabase PostgreSQL 核心表结构与 RPC 设计
- **表 1 `members`（会员表）**：`id` (uuid)、`name` (text)、`phone` (text, 建后缀/文本索引支持后4位查询)、`balance_cents` (bigint, 单位分，加 `CHECK (balance_cents >= 0)` 约束防透支)、`created_at`、`updated_at`。
- **表 2 `ledger_entries`（只追加资金流水表）**：`id` (uuid)、`request_id` (text, UNIQUE 唯一约束防网络重试/连点重复入账)、`member_id` (外键)、`entry_type` (`recharge` / `consume` / `void_reversal`)、`amount_cents` (bigint, 正负变动值)、`balance_after_cents` (bigint)、`payment_channel` (`wechat_qr` / `alipay_qr` / `cash` / `balance`)、`reversed_entry_id` (冲正关联的原流水ID)、`operator_id` (操作账号ID)、`note` (备注)、`created_at` (`now()`)。
- **核心防护**：
  - **RLS 策略**：关闭匿名公网读写，仅允许通过 Supabase Auth 登录的店主/店员账号调用 RPC 函数操作数据。
  - **PostgreSQL RPC 事务**：将“检查 `request_id` 幂等 → `SELECT ... FOR UPDATE` 锁行校验余额 → 更新 `members.balance_cents` → 插入 `ledger_entries`”全部写在服务端 SQL 函数中，客户端通过 `supabase.rpc('record_transaction', ...)` 一次调用完成。

### 4. Supabase 免费版在店里用的两个必做保障
- **防 7 天休眠**：在 GitHub 上建一个私有小仓库，用 GitHub Actions 每周一、周四自动 curl 一次 Supabase REST 接口（查一条轻量数据），彻底规避“过完年回来数据库被暂停”的风险。
- **定期自动备份**：免费版无官方备份，建议在 App 老板端加一个“一键导出全量会员与流水 CSV”按钮（或定期本地导出备份），防止极端情况丢失账本。

---

Research conducted on 2026-12-29.
