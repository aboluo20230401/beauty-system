# 美业数字化与会员管理系统 — 调研资料索引

本目录汇总导出自 NotebookLM 笔记本 **《美业数字化与会员管理系统选型指南》**（`3dd21eca-4e39-462e-8836-29000989681f`），共归档于 2026-12-30。

## 文件清单

| 文件 | 来源位置 | 说明 |
| --- | --- | --- |
| [00-独立理发店会员记账App开发文档与SQL脚本.md](./00-独立理发店会员记账App开发文档与SQL脚本.md) | Studio 报告 | 最核心落地文档：Flutter + Supabase 免费版架构、完整 SQL、UI 交互规格、保活脚本与 APK 打包清单 |
| [sql/01_init_barbershop_ledger.sql](./sql/01_init_barbershop_ledger.sql) | Studio 报告 2.2 / 笔记《会员账本架构》 | 独立提取的 PostgreSQL 初始化脚本，可直接复制到 Supabase SQL Editor 执行 |
| [01-微信小程序纯储值会员系统调研.md](./01-微信小程序纯储值会员系统调研.md) | 来源 Deep Research 1 | 微信小程序方案：扫码充值、报号后 4 位扣款、订阅消息/服务号模板/短信兜底与合规 |
| [02-小微单店轻量化小程序架构调研.md](./02-小微单店轻量化小程序架构调研.md) | 来源 Deep Research 2 | 云开发 vs MySQL、本金/赠金分账、双轨核销码与防重放 |
| [03-中国理发店会员系统深度调研.md](./03-中国理发店会员系统深度调研.md) | 来源 Deep Research 3 | 行业商业模式、主流美业 SaaS 对比与 2025 最高法预付式消费司法解释 |
| [04-Supabase独立App架构调研.md](./04-Supabase独立App架构调研.md) | 来源 Deep Research 4 | Supabase 免费版配额、开源案例对比（barbershop-ledger / stampee 等）与外部扫码记账闭环 |
| [05-微信服务号申请与认证费用调研摘要.md](./05-微信服务号申请与认证费用调研摘要.md) | 对话页 Deep Research 卡片 | 服务号申请条件与认证费用避坑（个体户与企业均为 300 元/年，非 30 元/年）；原完整报告尚未导入笔记本（`0/10 已导入`） |
| [06-参考来源清单.md](./06-参考来源清单.md) | 来源列表（44 条网页） | 全部网页来源标题与抓取状态（35 正常，9 抓取失败） |

> 说明：NotebookLM 中的两份已转换笔记分别为《独立理发店记账开发》（Studio 报告生成摘要，仅 238 字）和《会员账本架构》（与 [sql/01_init_barbershop_ledger.sql](./sql/01_init_barbershop_ledger.sql) 内容完全一致），未再重复存放。

## 落地前顺带核查到的 3 个工程细节

1. **`members.phone` 入库归一化**：`sql/01_init_barbershop_ledger.sql` 中 `phone` 有 `UNIQUE` 和 `char_length(trim(phone)) >= 4` 检查，但直接 `INSERT` 时不会自动 `trim()`（仅 `update_member_profile` 做了 `trim`），建议正式建表后补一个 `BEFORE INSERT OR UPDATE` 触发器统一 `trim(phone)`，避免前后空格导致尾号查询漏匹配或重复建档。
2. **GitHub Actions 保活与 RLS**：`keepalive.yml` 使用匿名 key 请求 `/rest/v1/members?select=id&limit=1` 时，由于 `members` 仅开放了 `TO authenticated` 读取，虽然通常能到达 PostgREST 并返回 `200 []` 从而保活，但上线后建议实际触发一次 `workflow_dispatch` 验证 HTTP 状态码确为 200（若需更稳妥，可建一个专门的 `health_check` RPC）。
3. **本金/赠金与微信服务号路线取舍**：文档 00/04 走“无赠金 + 外部扫码 + Flutter APK（零年费）”路线，文档 01/02/05 走“小程序 + 微信支付 + 服务号通知”路线。正式编码前建议先拍板最终采用哪条路线作为 MVP。
