# 基于 Supabase 免费版与 Flutter 的独立理发店会员记账 App 开发文档与完整 SQL 脚本

> 来源：NotebookLM 笔记本《美业数字化与会员管理系统选型指南》→ Studio 报告
> 归档日期：2026-12-30

针对小微单店理发店“顾客扫老板个人微信/支付宝收款码付款 + 店员在独立手机端记账”的日常经营模式，本开发文档整合了真实上线开源账本 barbershop-ledger、单店会员平台 stampee、Supabase 事务机制及 supabase_flutter v3 官方规范，提供可直接导入 Supabase 执行的完整 PostgreSQL 脚本与面向 Antigravity 的 Android APK 全栈开发规格。

## 1. 系统定位与总体技术架构

传统美业 SaaS 往往绑定复杂的多端预约、排班与线上支付资质，而小微单店理发店的核心诉求是“收款自由、记账确定、成本为零”。参考真实营业 20 年县城理发店的开源项目 z272065/barbershop-ledger 与单店开源方案 danlim26/stampee 的设计经验，本系统彻底绕开微信支付接口与小程序生态，将软件收敛为仅安装在老板和店员手机上的记账与收银终端。顾客无需下载 App 或关注公众号，到店消费或充值时直接扫描柜台张贴的老板个人微信或支付宝收款码，由店员在确认语音播报或到账后，于 App 内完成建档、充值入账或报号扣款。

在底层技术栈上，系统采用 Flutter + Supabase 免费版 的前后端分离架构，下表对比了各核心组件的技术选型与工程依据。

| 架构层级 | 选型方案 | 核心依据与工程考量 |
| --- | --- | --- |
| 移动端框架 | Flutter（supabase_flutter v3） | 一套代码可编译原生 Android APK；单店仅给店员装 APK 可直接规避苹果开发者账号每年 $99 费用与审核流程 |
| 数据与鉴权底座 | Supabase（PostgreSQL + Auth + RLS） | 免费版提供 500MB 数据库（约可存 370 万行流水）、50,000 月活与 5GB 流量，满足单店数十年记账需求 |
| 账本一致性机制 | PostgreSQL RPC 存储过程 + 触发器 | 客户端 SDK 不支持跨请求事务，充值、扣款与冲正必须封装为服务端 plpgsql 函数在单个 ACID 事务中完成 |
| 权限隔离 | Supabase Auth + RLS 行级安全策略 | 借鉴 KillyBarbershop 的 JWT 角色控制理念，关闭匿名公网读写，仅允许已登录店员账号访问业务数据 |

这种架构将所有涉及资金计算与状态校验的逻辑全部下沉到 PostgreSQL 数据库层，移动端仅承担“检索展示、防误触二次确认、生成幂等请求号并调用 RPC”的职责，从而在弱网或店员连点环境下依然保证账目绝对一致。

## 2. Supabase PostgreSQL 完整建表、触发器、RLS 与 RPC 事务脚本

### 2.1 数据库设计核心铁律

在执行建表脚本前，开发与数据库维护必须严格遵守四条源自 barbershop-ledger 与 Supabase 事务最佳实践的底层原则：

- **金额一律以“分（bigint）”存储**：数据库中严禁使用浮点数存储金额，所有余额与流水变动均以整数“分”为单位（例如 100 元存为 10000），仅在 Flutter UI 层展示时除以 100 格式化为元，彻底消除小数精度丢失。
- **流水只追加，错账靠红字冲正**：ledger_entries 表采用 Append-only（只增不改）设计，并通过数据库触发器物理拦截 UPDATE 与 DELETE 操作。手动输入金额出错时（如将 100 误输为 1000），严禁修改历史行，必须调用冲正函数生成一笔金额相反的红字流水冲平错账。
- **无赠金纯实付模型**：系统不设赠金账户或折扣折算逻辑，充值金额即顾客实际支付金额，余额校验通过 CHECK (balance_cents >= 0) 约束在数据库层兜底防透支。
- **结构化幂等防重与行级锁**：每笔客户端发起的资金操作必须携带前端生成的唯一 request_id（UNIQUE 约束），配合事务内的 SELECT ... FOR UPDATE 行级锁，防止店员在手机信号不佳时连点“确认”导致重复扣款或重复入账。此外，客户端禁止直接 UPDATE 会员表余额，资料修改与资金变动全部收口至 SECURITY DEFINER RPC 函数中执行。

### 2.2 完整 SQL 脚本（可直接复制至 Supabase SQL Editor 运行）

> 独立 SQL 文件见：[01_init_barbershop_ledger.sql](./sql/01_init_barbershop_ledger.sql)

以下脚本包含扩展启用、会员表与流水表定义、不可变账本触发器、RLS 权限策略，以及核心业务 RPC 函数。

```sql
-- ============================================================================
-- 1. 基础扩展与表结构定义
-- ============================================================================
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- 会员表：存储顾客基本信息与当前实时余额（单位：分）
CREATE TABLE public.members (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL CHECK (char_length(trim(name)) > 0),
    phone TEXT NOT NULL UNIQUE CHECK (char_length(trim(phone)) >= 4),
    balance_cents BIGINT NOT NULL DEFAULT 0 CHECK (balance_cents >= 0),
    note TEXT DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 为手机号与姓名建立索引，支撑门店端通过完整手机号、后4位或姓名快速检索
CREATE INDEX idx_members_phone ON public.members (phone);
CREATE INDEX idx_members_phone_last4 ON public.members (right(phone, 4));
CREATE INDEX idx_members_name ON public.members (name);

-- 资金流水表：只追加不删改的审计账本
CREATE TABLE public.ledger_entries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    request_id TEXT NOT NULL UNIQUE, -- 客户端生成的幂等唯一键（UUID）
    member_id UUID NOT NULL REFERENCES public.members(id) ON DELETE RESTRICT,
    entry_type TEXT NOT NULL CHECK (entry_type IN ('recharge', 'consume', 'void_reversal')),
    amount_cents BIGINT NOT NULL CHECK (amount_cents <> 0), -- 充值为正，扣款为负，冲正为原流水相反数
    balance_after_cents BIGINT NOT NULL CHECK (balance_after_cents >= 0),
    payment_channel TEXT NOT NULL CHECK (payment_channel IN ('wechat_qr', 'alipay_qr', 'cash', 'balance', 'reversal')),
    reversed_entry_id UUID REFERENCES public.ledger_entries(id) ON DELETE RESTRICT,
    operator_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
    note TEXT DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 防止同一笔流水被重复冲正：同一 reversed_entry_id 只能被冲正一次
CREATE UNIQUE INDEX idx_ledger_unique_reversal
    ON public.ledger_entries (reversed_entry_id)
    WHERE reversed_entry_id IS NOT NULL;

CREATE INDEX idx_ledger_member_created ON public.ledger_entries (member_id, created_at DESC);
CREATE INDEX idx_ledger_created_at ON public.ledger_entries (created_at DESC);

-- ============================================================================
-- 2. 触发器执法：自动更新时间戳 & 物理禁止篡改/删除流水
-- ============================================================================
CREATE OR REPLACE FUNCTION public.handle_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = now();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_members_updated_at
    BEFORE UPDATE ON public.members
    FOR EACH ROW
    EXECUTE FUNCTION public.handle_updated_at();

CREATE OR REPLACE FUNCTION public.prevent_ledger_mutation()
RETURNS TRIGGER AS $$
BEGIN
    RAISE EXCEPTION '账本流水禁止修改或删除，错账请使用红字冲正功能 (Operation: %)', TG_OP;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_ledger_immutable
    BEFORE UPDATE OR DELETE ON public.ledger_entries
    FOR EACH ROW
    EXECUTE FUNCTION public.prevent_ledger_mutation();

-- ============================================================================
-- 3. RLS（行级安全策略）：关闭匿名访问，仅限已登录店员/老板操作
-- ============================================================================
ALTER TABLE public.members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ledger_entries ENABLE ROW LEVEL SECURITY;

-- 允许已登录店员查询会员列表与流水（用于查卡、对账与 CSV 导出）
CREATE POLICY "Authenticated staff can select members"
    ON public.members FOR SELECT
    TO authenticated
    USING (true);

CREATE POLICY "Authenticated staff can insert members"
    ON public.members FOR INSERT
    TO authenticated
    WITH CHECK (true);

CREATE POLICY "Authenticated staff can select ledger"
    ON public.ledger_entries FOR SELECT
    TO authenticated
    USING (true);

-- 注意：不开放客户端直接 UPDATE/DELETE members，也不开放直接写入 ledger_entries，
-- 资料修改与资金写入统一通过下方的 SECURITY DEFINER RPC 函数在事务内完成，确保 balance_cents 无法被客户端绕过篡改。

-- ============================================================================
-- 4. 核心 RPC 事务函数
-- ============================================================================

-- 函数 A：按手机号、手机后4位或姓名检索会员
CREATE OR REPLACE FUNCTION public.search_members(p_query TEXT)
RETURNS TABLE (
    id UUID,
    name TEXT,
    phone TEXT,
    balance_cents BIGINT,
    updated_at TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_q TEXT := trim(coalesce(p_query, ''));
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION '未授权访问：请先登录店员账号';
    END IF;

    IF v_q = '' THEN
        RETURN QUERY
        SELECT m.id, m.name, m.phone, m.balance_cents, m.updated_at
        FROM public.members m
        ORDER BY m.updated_at DESC
        LIMIT 30;
    ELSE
        RETURN QUERY
        SELECT m.id, m.name, m.phone, m.balance_cents, m.updated_at
        FROM public.members m
        WHERE m.phone = v_q
           OR right(m.phone, 4) = v_q
           OR m.phone ILIKE '%' || v_q || '%'
           OR m.name ILIKE '%' || v_q || '%'
        ORDER BY
            CASE WHEN m.phone = v_q THEN 0
                 WHEN right(m.phone, 4) = v_q THEN 1
                 ELSE 2 END,
            m.updated_at DESC
        LIMIT 30;
    END IF;
END;
$$;

-- 函数 B：安全修改会员基础资料（隔离 balance_cents，防止客户端误改余额）
CREATE OR REPLACE FUNCTION public.update_member_profile(
    p_member_id UUID,
    p_name TEXT,
    p_phone TEXT,
    p_note TEXT DEFAULT ''
)
RETURNS public.members
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_updated public.members%ROWTYPE;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION '未授权操作：请先登录';
    END IF;

    UPDATE public.members
    SET name = trim(p_name),
        phone = trim(p_phone),
        note = coalesce(p_note, '')
    WHERE id = p_member_id
    RETURNING * INTO v_updated;

    IF NOT FOUND THEN
        RAISE EXCEPTION '未找到指定会员';
    END IF;

    RETURN v_updated;
END;
$$;

-- 函数 C：原子充值与消费扣款（ACID 事务 + request_id 幂等 + 行锁防并发）
CREATE OR REPLACE FUNCTION public.record_transaction(
    p_request_id TEXT,
    p_member_id UUID,
    p_entry_type TEXT,       -- 'recharge' 或 'consume'
    p_amount_cents BIGINT,   -- 必须传入正整数（分）
    p_payment_channel TEXT,  -- 充值时: 'wechat_qr' / 'alipay_qr' / 'cash'；消费时: 'balance'
    p_note TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_operator_id UUID := auth.uid();
    v_existing public.ledger_entries%ROWTYPE;
    v_member public.members%ROWTYPE;
    v_signed_amount BIGINT;
    v_new_balance BIGINT;
    v_new_entry public.ledger_entries%ROWTYPE;
BEGIN
    -- 1. 身份与参数基础校验
    IF v_operator_id IS NULL THEN
        RAISE EXCEPTION '未授权操作：请先登录';
    END IF;

    IF trim(coalesce(p_request_id, '')) = '' THEN
        RAISE EXCEPTION '缺少幂等请求标识 request_id';
    END IF;

    IF p_amount_cents IS NULL OR p_amount_cents <= 0 THEN
        RAISE EXCEPTION '操作金额必须大于 0 分';
    END IF;

    IF p_entry_type NOT IN ('recharge', 'consume') THEN
        RAISE EXCEPTION '无效的交易类型: %', p_entry_type;
    END IF;

    IF p_entry_type = 'recharge' AND p_payment_channel NOT IN ('wechat_qr', 'alipay_qr', 'cash') THEN
        RAISE EXCEPTION '充值渠道无效: %', p_payment_channel;
    END IF;

    IF p_entry_type = 'consume' AND p_payment_channel <> 'balance' THEN
        RAISE EXCEPTION '消费扣款渠道必须为 balance';
    END IF;

    -- 2. 幂等检查：若该 request_id 已落库，直接返回历史结果，防止弱网连点重复记账
    SELECT * INTO v_existing
    FROM public.ledger_entries
    WHERE request_id = p_request_id;

    IF FOUND THEN
        SELECT * INTO v_member FROM public.members WHERE id = v_existing.member_id;
        RETURN jsonb_build_object(
            'duplicated', true,
            'entry_id', v_existing.id,
            'member_id', v_existing.member_id,
            'member_name', v_member.name,
            'amount_cents', v_existing.amount_cents,
            'balance_after_cents', v_existing.balance_after_cents,
            'created_at', v_existing.created_at
        );
    END IF;

    -- 3. 锁定会员行，防止同一会员并发操作导致余额计算错乱
    SELECT * INTO v_member
    FROM public.members
    WHERE id = p_member_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION '未找到指定会员';
    END IF;

    -- 4. 计算变动金额与校验余额
    IF p_entry_type = 'recharge' THEN
        v_signed_amount := p_amount_cents;
    ELSE
        v_signed_amount := -p_amount_cents;
        IF v_member.balance_cents < p_amount_cents THEN
            RAISE EXCEPTION '会员余额不足：当前余额 % 分，需扣款 % 分', v_member.balance_cents, p_amount_cents;
        END IF;
    END IF;

    v_new_balance := v_member.balance_cents + v_signed_amount;

    -- 5. 更新会员余额并写入不可变流水
    UPDATE public.members
    SET balance_cents = v_new_balance
    WHERE id = p_member_id;

    INSERT INTO public.ledger_entries (
        request_id, member_id, entry_type, amount_cents,
        balance_after_cents, payment_channel, operator_id, note
    )
    VALUES (
        p_request_id, p_member_id, p_entry_type, v_signed_amount,
        v_new_balance, p_payment_channel, v_operator_id, coalesce(p_note, '')
    )
    RETURNING * INTO v_new_entry;

    RETURN jsonb_build_object(
        'duplicated', false,
        'entry_id', v_new_entry.id,
        'member_id', v_member.id,
        'member_name', v_member.name,
        'amount_cents', v_new_entry.amount_cents,
        'balance_after_cents', v_new_balance,
        'created_at', v_new_entry.created_at
    );
END;
$$;

-- 函数 D：红字冲正（撤销错账，保留原流水并追加反向流水）
CREATE OR REPLACE FUNCTION public.reverse_ledger_entry(
    p_request_id TEXT,
    p_target_entry_id UUID,
    p_note TEXT DEFAULT '手动错账冲正'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_operator_id UUID := auth.uid();
    v_existing public.ledger_entries%ROWTYPE;
    v_target public.ledger_entries%ROWTYPE;
    v_member public.members%ROWTYPE;
    v_reverse_amount BIGINT;
    v_new_balance BIGINT;
    v_new_entry public.ledger_entries%ROWTYPE;
BEGIN
    IF v_operator_id IS NULL THEN
        RAISE EXCEPTION '未授权操作：请先登录';
    END IF;

    -- 幂等检查
    SELECT * INTO v_existing
    FROM public.ledger_entries
    WHERE request_id = p_request_id;

    IF FOUND THEN
        RETURN jsonb_build_object(
            'duplicated', true,
            'entry_id', v_existing.id,
            'balance_after_cents', v_existing.balance_after_cents
        );
    END IF;

    -- 锁定目标流水与对应会员行
    SELECT * INTO v_target
    FROM public.ledger_entries
    WHERE id = p_target_entry_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION '目标流水不存在';
    END IF;

    IF v_target.entry_type = 'void_reversal' THEN
        RAISE EXCEPTION '冲正流水本身不能再次被冲正';
    END IF;

    IF EXISTS (SELECT 1 FROM public.ledger_entries WHERE reversed_entry_id = p_target_entry_id) THEN
        RAISE EXCEPTION '该笔流水已被撤销，请勿重复冲正';
    END IF;

    SELECT * INTO v_member
    FROM public.members
    WHERE id = v_target.member_id
    FOR UPDATE;

    v_reverse_amount := -v_target.amount_cents;
    v_new_balance := v_member.balance_cents + v_reverse_amount;

    IF v_new_balance < 0 THEN
        RAISE EXCEPTION '冲正后会员余额将变为负数（% 分），说明部分充值已被消费，请先处理后续消费流水', v_new_balance;
    END IF;

    UPDATE public.members
    SET balance_cents = v_new_balance
    WHERE id = v_member.id;

    INSERT INTO public.ledger_entries (
        request_id, member_id, entry_type, amount_cents,
        balance_after_cents, payment_channel, reversed_entry_id, operator_id, note
    )
    VALUES (
        p_request_id, v_member.id, 'void_reversal', v_reverse_amount,
        v_new_balance, 'reversal', p_target_entry_id, v_operator_id, coalesce(p_note, '红字冲正')
    )
    RETURNING * INTO v_new_entry;

    RETURN jsonb_build_object(
        'duplicated', false,
        'entry_id', v_new_entry.id,
        'reversed_entry_id', p_target_entry_id,
        'amount_cents', v_new_entry.amount_cents,
        'balance_after_cents', v_new_balance,
        'created_at', v_new_entry.created_at
    );
END;
$$;
```

## 3. Flutter 客户端工程架构与 Supabase v3 集成规范

在 Antigravity 中创建 Flutter 工程时，需特别注意使用 supabase_flutter v3 的最新 API 规范（部分旧版教程中的 v2 写法已无法编译）。初始化时在项目根目录引入官方客户端与强类型生成工具：

```bash
flutter pub add supabase_flutter uuid intl path_provider share_plus
flutter pub add dev:supabase_typegen dev:supabase_test
```

在执行完上述 SQL 后，可通过 Supabase CLI 生成强类型 Dart 模型（`supabase gen types --lang dart > lib/supabase_schema.g.dart`），也可直接使用模型类映射 JSON 返回值。应用启动入口 `lib/main.dart` 的标准初始化方式如下：

```dart
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(
    url: 'https://your-project.supabase.co',
    publishableKey: 'your-publishable-key',
  );
  runApp(const BarbershopLedgerApp());
}
```

针对海外 Supabase 节点在中国大陆访问可能出现的网络延迟（通常大于 200ms）与偶发抖动，Flutter 客户端在封装 SupabaseService 时应遵循三项工程规则：

- **固定请求幂等键**：所有写操作（record_transaction、reverse_ledger_entry）在用户打开确认弹窗时即通过 `Uuid().v4()` 生成固定 request_id，若请求超时引发客户端重试，必须复用同一个 request_id 以利用数据库的幂等拦截。
- **整型“分”换算**：所有金额输入在 UI 层接收字符串后，统一转换为整型“分”（如 `(double.parse(input) * 100).round()`）再传入 RPC 参数。
- **账本联合查询与退卡清零**：在“今日账本”与“CSV 导出”界面中，可直接通过 PostgREST 联合查询获取流水与会员信息；若遇到顾客退卡清零，直接调用 record_transaction 将 entry_type 设为 consume、amount_cents 设为当前全部余额并在 note 标注“退卡清零”即可。

```dart
// 1. 调用原子记账 RPC 示例
final response = await Supabase.instance.client.rpc(
  'record_transaction',
  params: {
    'p_request_id': requestId, // 打开确认弹窗时生成的 UUID v4
    'p_member_id': memberId,
    'p_entry_type': 'consume', // 或 'recharge'
    'p_amount_cents': amountCents,
    'p_payment_channel': 'balance', // 充值时传 'wechat_qr' / 'alipay_qr' / 'cash'
    'p_note': note,
  },
);

// 2. 联合查询流水与会员姓名/手机示例
final logs = await Supabase.instance.client
    .from('ledger_entries')
    .select('*, members(name, phone)')
    .order('created_at', ascending: false)
    .limit(100);
```

## 4. 核心业务流程与 Android UI 交互规格

参考 barbershop-ledger 在真实门店手机端落地的交互经验，理发店高峰期操作必须追求“单手可点、防误触、大字核对”，且所有提示与二次确认应采用页面内弹窗或底部抽屉（ModalBottomSheet），避免原生系统弹窗在不同安卓机型上被遮挡或打断操作流。

| 页面模块 | 核心功能与字段 | 交互与防错要求 |
| --- | --- | --- |
| 店员登录页 | 邮箱 + 密码登录（Supabase Auth） | 在 Supabase 控制台预先为老板和店员创建账号，关闭公开注册；登录态本地持久化，免频繁重复输入 |
| 首页 / 查卡扣款 | 顶部数字键盘或搜索框（支持手机号全号、后 4 位、姓名模糊检索） | 输入后 4 位时列出所有匹配候选人（显示姓名、脱敏手机号如 138****1234、当前余额），点选后弹出消费金额输入框与“本次扣款 + 剩余余额”大字确认框；扣款成功后全屏高亮展示本次消费与剩余金额，方便直接给顾客看一眼 |
| 扫码收款与充值 | 新建会员建档 + 选择已有会员充值 | 门店贴老板个人微信/支付宝收款码，店员听到收款播报后选择渠道（微信码/支付宝码/现金）并输入实收金额；弹出大字二次确认框核对姓名、尾号与金额后提交 |
| 今日账本与红字冲正 | 按日期筛选流水列表、当日充值/消费汇总 | 列表展示时间戳、会员姓名、变动金额与操作后余额；针对尚未被撤销的 recharge / consume 流水提供“撤销”按钮（触控高度不低于 48px），页面内二次确认后调用 reverse_ledger_entry，原行保留并标记“已冲正” |
| 会员管理与数据备份 | 会员资料修改、全量数据导出 | 调用 update_member_profile RPC 修改姓名/手机号；提供“一键导出全部会员与流水 CSV”按钮，生成包含 UTF-8 BOM 的 .csv 文件并通过系统分享面板存至手机本地或微信收藏 |

## 5. Supabase 免费版运维保障与 Android APK 打包交付清单

虽然 Supabase 免费版的 500MB 容量对单店理发店而言绰绰有余（约可容纳 370 万行流水），但其连续 7 天无数据库查询自动暂停（暂停后数据不会删除，1 年内可一键恢复，但会导致 App 无法连接）与不提供官方自动备份这两项限制，必须在系统交付前通过工程手段彻底闭环。下表总结了免费版核心配额与对应的门店兜底方案。

| 免费版限制项 | 官方配额/规则 | 门店落地应对方案 |
| --- | --- | --- |
| 数据库容量 | 500MB（固定 2GB 磁盘上限） | 仅存文字与整数流水，不存图片文件，单店可用数十年 |
| 7 天休眠机制 | 连续 7 天无 API 查询自动暂停项目 | 在 GitHub 建私有仓库，配置 GitHub Actions 每周一、周四自动请求一次 Supabase REST 接口保活 |
| 官方备份 | 免费版无自动备份与时间点恢复 | App 内置“一键导出 CSV”按钮，老板每周日点一次备份至手机或微信；开发者亦可定期用 pg_dump 导出 |
| 网络连接 | 海外节点国内访问存在 >200ms 延迟 | Flutter 请求设置合理超时与加载锁定状态（Loading 期间禁用提交按钮），配合 request_id 安全重试 |

### 5.1 防 7 天休眠 GitHub Actions 脚本

在 GitHub 私有仓库的 `.github/workflows/keepalive.yml` 中配置以下定时任务，并在仓库 Secrets 中填入 SUPABASE_URL 与 SUPABASE_ANON_KEY（Publishable Key）：

```yaml
name: Supabase Keepalive
on:
  schedule:
    - cron: '0 2 * * 1,4' # 每周一、周四 UTC 02:00（北京时间 10:00）自动执行
  workflow_dispatch:

jobs:
  ping:
    runs-on: ubuntu-latest
    steps:
      - name: Query Supabase REST API
        run: |
          curl -s -f "${{ secrets.SUPABASE_URL }}/rest/v1/members?select=id&limit=1" \
            -H "apikey: ${{ secrets.SUPABASE_ANON_KEY }}" \
            -H "Authorization: Bearer ${{ secrets.SUPABASE_ANON_KEY }}" > /dev/null
```

### 5.2 Android APK 构建与安装交付命令

在 Antigravity 完成代码编写与 supabase_test 单元测试验证后，在项目根目录执行以下命令生成可直接分发给老板和店员安卓手机安装的 Release APK（文件输出路径为 `build/app/outputs/flutter-apk/app-release.apk`）：

```bash
flutter clean
flutter pub get
flutter build apk --release
```

上线前需使用测试会员完成一轮完整闭环验证：新建会员 → 模拟微信扫码收款后录入充值 100 元 → 报手机号后 4 位扣款 35 元（验证余额变为 65 元） → 故意误扣一笔后点击“撤销”执行红字冲正（验证余额恢复且历史流水保留） → 测试连续快速双击提交按钮（验证 request_id 拦截重复入账） → 导出 CSV 验证时间戳与账目完全一致。
