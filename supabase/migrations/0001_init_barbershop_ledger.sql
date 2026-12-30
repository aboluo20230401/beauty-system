-- ============================================================================
-- 0001_init_barbershop_ledger.sql
-- 美业会员账本（单店小微理发店/美业门店）— Supabase PostgreSQL 正式初始化脚本
-- 特点：
--   1. 所有金额严格以整数「分」(BIGINT) 存储，零浮点误差
--   2. 会员姓名与手机号通过 BEFORE 触发器自动去首尾空格归一化
--   3. 资金流水 ledger_entries 物理不可变（UPDATE/DELETE 触发器拦截），错账只走红字冲正
--   4. RLS 禁止匿名读写，资金与资料写操作统一收口至 SECURITY DEFINER RPC 事务函数
--   5. 幂等 request_id + SELECT ... FOR UPDATE 行锁防弱网连点与并发串账
--   6. 专用轻量 health_check() RPC 供 GitHub Actions 防 7 天休眠保活（不暴露任何业务数据）
-- ============================================================================

-- ============================================================================
-- 1. 基础扩展与表结构定义
-- ============================================================================
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- 会员表：存储顾客基本信息与当前实时余额（单位：分）
CREATE TABLE IF NOT EXISTS public.members (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL CHECK (char_length(trim(name)) > 0),
    phone TEXT NOT NULL UNIQUE CHECK (char_length(trim(phone)) >= 4),
    balance_cents BIGINT NOT NULL DEFAULT 0 CHECK (balance_cents >= 0),
    note TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_members_phone ON public.members (phone);
CREATE INDEX IF NOT EXISTS idx_members_phone_last4 ON public.members (right(phone, 4));
CREATE INDEX IF NOT EXISTS idx_members_name ON public.members (name);

-- 资金流水表：只追加不删改的审计账本
CREATE TABLE IF NOT EXISTS public.ledger_entries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    request_id TEXT NOT NULL UNIQUE, -- 客户端生成的幂等唯一键（UUID v4）
    member_id UUID NOT NULL REFERENCES public.members(id) ON DELETE RESTRICT,
    entry_type TEXT NOT NULL CHECK (entry_type IN ('recharge', 'consume', 'void_reversal')),
    amount_cents BIGINT NOT NULL CHECK (amount_cents <> 0), -- 充值为正，扣款为负，冲正为原流水相反数
    balance_after_cents BIGINT NOT NULL CHECK (balance_after_cents >= 0),
    payment_channel TEXT NOT NULL CHECK (payment_channel IN ('wechat_qr', 'alipay_qr', 'cash', 'balance', 'reversal')),
    reversed_entry_id UUID REFERENCES public.ledger_entries(id) ON DELETE RESTRICT,
    operator_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
    note TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 防止同一笔流水被重复冲正：同一 reversed_entry_id 只能被冲正一次
CREATE UNIQUE INDEX IF NOT EXISTS idx_ledger_unique_reversal
    ON public.ledger_entries (reversed_entry_id)
    WHERE reversed_entry_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_ledger_member_created ON public.ledger_entries (member_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_ledger_created_at ON public.ledger_entries (created_at DESC);

-- ============================================================================
-- 2. 触发器执法：姓名/手机号自动归一化、自动更新时间戳、物理禁止篡改/删除流水
-- ============================================================================
CREATE OR REPLACE FUNCTION public.normalize_member_fields()
RETURNS TRIGGER AS $$
BEGIN
    NEW.name := trim(coalesce(NEW.name, ''));
    NEW.phone := trim(coalesce(NEW.phone, ''));
    NEW.note := coalesce(NEW.note, '');
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_members_normalize ON public.members;
CREATE TRIGGER trg_members_normalize
    BEFORE INSERT OR UPDATE ON public.members
    FOR EACH ROW
    EXECUTE FUNCTION public.normalize_member_fields();

CREATE OR REPLACE FUNCTION public.handle_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = now();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_members_updated_at ON public.members;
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

DROP TRIGGER IF EXISTS trg_ledger_immutable ON public.ledger_entries;
CREATE TRIGGER trg_ledger_immutable
    BEFORE UPDATE OR DELETE ON public.ledger_entries
    FOR EACH ROW
    EXECUTE FUNCTION public.prevent_ledger_mutation();

-- ============================================================================
-- 3. RLS（行级安全策略）：关闭匿名访问，仅限已登录店员/老板操作
-- ============================================================================
ALTER TABLE public.members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ledger_entries ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Authenticated staff can select members" ON public.members;
CREATE POLICY "Authenticated staff can select members"
    ON public.members FOR SELECT
    TO authenticated
    USING (true);

DROP POLICY IF EXISTS "Authenticated staff can insert members" ON public.members;
CREATE POLICY "Authenticated staff can insert members"
    ON public.members FOR INSERT
    TO authenticated
    WITH CHECK (balance_cents = 0);

DROP POLICY IF EXISTS "Authenticated staff can select ledger" ON public.ledger_entries;
CREATE POLICY "Authenticated staff can select ledger"
    ON public.ledger_entries FOR SELECT
    TO authenticated
    USING (true);

-- 说明：
-- 1. INSERT members 额外校验 WITH CHECK (balance_cents = 0)，防止客户端建档时绕过流水直接写余额；
--    新建会员首充必须再调用 record_transaction 产生规范流水。
-- 2. 不开放客户端直接 UPDATE/DELETE members，也不开放直接写入 ledger_entries；
--    资料修改与资金变动统一通过下方 SECURITY DEFINER RPC 函数在事务内完成。

-- ============================================================================
-- 4. 核心 RPC 事务函数
-- ============================================================================

-- 函数 0：轻量保活检查（供 GitHub Actions 定时防止 Supabase 免费版 7 天休眠，不暴露业务数据）
CREATE OR REPLACE FUNCTION public.health_check()
RETURNS JSONB
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT jsonb_build_object('ok', true, 'ts', now());
$$;

GRANT EXECUTE ON FUNCTION public.health_check() TO anon, authenticated;

-- 函数 A：按手机号、手机后 4 位或姓名检索会员
CREATE OR REPLACE FUNCTION public.search_members(p_query TEXT)
RETURNS TABLE (
    id UUID,
    name TEXT,
    phone TEXT,
    balance_cents BIGINT,
    note TEXT,
    created_at TIMESTAMPTZ,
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
        SELECT m.id, m.name, m.phone, m.balance_cents, m.note, m.created_at, m.updated_at
        FROM public.members m
        ORDER BY m.updated_at DESC
        LIMIT 50;
    ELSE
        RETURN QUERY
        SELECT m.id, m.name, m.phone, m.balance_cents, m.note, m.created_at, m.updated_at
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
        LIMIT 50;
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

    -- 幂等检查：若该 request_id 已落库，直接返回历史结果，防止弱网连点重复记账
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

    -- 锁定会员行，防止同一会员并发操作导致余额计算错乱
    SELECT * INTO v_member
    FROM public.members
    WHERE id = p_member_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION '未找到指定会员';
    END IF;

    IF p_entry_type = 'recharge' THEN
        v_signed_amount := p_amount_cents;
    ELSE
        v_signed_amount := -p_amount_cents;
        IF v_member.balance_cents < p_amount_cents THEN
            RAISE EXCEPTION '会员余额不足：当前余额 % 分，需扣款 % 分', v_member.balance_cents, p_amount_cents;
        END IF;
    END IF;

    v_new_balance := v_member.balance_cents + v_signed_amount;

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

    IF trim(coalesce(p_request_id, '')) = '' THEN
        RAISE EXCEPTION '缺少幂等请求标识 request_id';
    END IF;

    -- 幂等检查
    SELECT * INTO v_existing
    FROM public.ledger_entries
    WHERE request_id = p_request_id;

    IF FOUND THEN
        RETURN jsonb_build_object(
            'duplicated', true,
            'entry_id', v_existing.id,
            'reversed_entry_id', v_existing.reversed_entry_id,
            'amount_cents', v_existing.amount_cents,
            'balance_after_cents', v_existing.balance_after_cents,
            'created_at', v_existing.created_at
        );
    END IF;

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
