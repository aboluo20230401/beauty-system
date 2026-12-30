-- ============================================================================
-- 0001_init_barbershop_ledger.sql
-- 美业会员账本（多老板强隔离 + 独立前缀 beauty_*，可安全复用现有 Supabase 数据库）
--
-- 核心安全与架构特性：
--   1. 独立命名前缀 beauty_*：全部表、索引、触发器、RPC 函数均带 beauty_ 前缀，
--      不会触碰或影响同库内其他项目（如 people's restrant）的任何现有表与数据。
--   2. 多老板数据强隔离（Multi-Tenant RLS）：
--      每位老板用自己的邮箱登录（auth.uid()），自动拥有专属的门店配置（beauty_shop_profiles）、
--      会员档案（beauty_members）与资金流水（beauty_ledger_entries）；
--      RLS 与所有 RPC 函数均强制校验 owner_id = auth.uid()，物理杜绝跨店串账。
--   3. 金额一律以整数「分」(BIGINT) 存储，零浮点误差。
--   4. 手机号在同门店内唯一 UNIQUE(owner_id, phone)，不同门店可各自建档相同手机号顾客。
--   5. 流水表 beauty_ledger_entries 物理不可变（触发器拦截 UPDATE/DELETE），错账只走红字冲正。
--   6. 幂等 UNIQUE(owner_id, request_id) + SELECT ... FOR UPDATE 行锁防弱网连点与并发串账。
--   7. 专用轻量 beauty_health_check() RPC 供 GitHub Actions 防 7 天休眠保活。
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- ============================================================================
-- 1. 表结构与索引（全部独立 beauty_* 前缀）
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.beauty_shop_profiles (
    owner_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    shop_name TEXT NOT NULL DEFAULT '我的美业门店' CHECK (char_length(trim(shop_name)) > 0),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.beauty_members (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_id UUID NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE RESTRICT,
    name TEXT NOT NULL CHECK (char_length(trim(name)) > 0),
    phone TEXT NOT NULL CHECK (char_length(trim(phone)) >= 4),
    balance_cents BIGINT NOT NULL DEFAULT 0 CHECK (balance_cents >= 0),
    note TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT uq_beauty_members_owner_phone UNIQUE (owner_id, phone)
);

CREATE INDEX IF NOT EXISTS idx_beauty_members_owner_updated
    ON public.beauty_members (owner_id, updated_at DESC);
CREATE INDEX IF NOT EXISTS idx_beauty_members_owner_phone
    ON public.beauty_members (owner_id, phone);
CREATE INDEX IF NOT EXISTS idx_beauty_members_owner_phone_last4
    ON public.beauty_members (owner_id, right(phone, 4));
CREATE INDEX IF NOT EXISTS idx_beauty_members_owner_name
    ON public.beauty_members (owner_id, name);

CREATE TABLE IF NOT EXISTS public.beauty_ledger_entries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_id UUID NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE RESTRICT,
    request_id TEXT NOT NULL,
    member_id UUID NOT NULL REFERENCES public.beauty_members(id) ON DELETE RESTRICT,
    entry_type TEXT NOT NULL CHECK (entry_type IN ('recharge', 'consume', 'void_reversal')),
    amount_cents BIGINT NOT NULL CHECK (amount_cents <> 0),
    balance_after_cents BIGINT NOT NULL CHECK (balance_after_cents >= 0),
    payment_channel TEXT NOT NULL CHECK (payment_channel IN ('wechat_qr', 'alipay_qr', 'cash', 'balance', 'reversal')),
    reversed_entry_id UUID REFERENCES public.beauty_ledger_entries(id) ON DELETE RESTRICT,
    operator_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
    note TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT uq_beauty_ledger_owner_request UNIQUE (owner_id, request_id)
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_beauty_ledger_unique_reversal
    ON public.beauty_ledger_entries (reversed_entry_id)
    WHERE reversed_entry_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_beauty_ledger_owner_created
    ON public.beauty_ledger_entries (owner_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_beauty_ledger_owner_member_created
    ON public.beauty_ledger_entries (owner_id, member_id, created_at DESC);

-- ============================================================================
-- 2. 触发器执法：姓名/手机号自动归一化、时间戳更新、物理禁止篡改/删除流水
-- ============================================================================
CREATE OR REPLACE FUNCTION public.beauty_normalize_member_fields()
RETURNS TRIGGER AS $$
BEGIN
    NEW.name := trim(coalesce(NEW.name, ''));
    NEW.phone := trim(coalesce(NEW.phone, ''));
    NEW.note := coalesce(NEW.note, '');
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_beauty_members_normalize ON public.beauty_members;
CREATE TRIGGER trg_beauty_members_normalize
    BEFORE INSERT OR UPDATE ON public.beauty_members
    FOR EACH ROW
    EXECUTE FUNCTION public.beauty_normalize_member_fields();

CREATE OR REPLACE FUNCTION public.beauty_handle_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = now();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_beauty_members_updated_at ON public.beauty_members;
CREATE TRIGGER trg_beauty_members_updated_at
    BEFORE UPDATE ON public.beauty_members
    FOR EACH ROW
    EXECUTE FUNCTION public.beauty_handle_updated_at();

DROP TRIGGER IF EXISTS trg_beauty_shop_profiles_updated_at ON public.beauty_shop_profiles;
CREATE TRIGGER trg_beauty_shop_profiles_updated_at
    BEFORE UPDATE ON public.beauty_shop_profiles
    FOR EACH ROW
    EXECUTE FUNCTION public.beauty_handle_updated_at();

CREATE OR REPLACE FUNCTION public.beauty_prevent_ledger_mutation()
RETURNS TRIGGER AS $$
BEGIN
    RAISE EXCEPTION '账本流水禁止修改或删除，错账请使用红字冲正功能 (Operation: %)', TG_OP;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_beauty_ledger_immutable ON public.beauty_ledger_entries;
CREATE TRIGGER trg_beauty_ledger_immutable
    BEFORE UPDATE OR DELETE ON public.beauty_ledger_entries
    FOR EACH ROW
    EXECUTE FUNCTION public.beauty_prevent_ledger_mutation();

-- ============================================================================
-- 3. RLS（行级安全策略）：严格按 owner_id = auth.uid() 隔离每位老板数据
-- ============================================================================
ALTER TABLE public.beauty_shop_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.beauty_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.beauty_ledger_entries ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Beauty owner select own shop" ON public.beauty_shop_profiles;
CREATE POLICY "Beauty owner select own shop"
    ON public.beauty_shop_profiles FOR SELECT
    TO authenticated
    USING (owner_id = auth.uid());

DROP POLICY IF EXISTS "Beauty owner insert own shop" ON public.beauty_shop_profiles;
CREATE POLICY "Beauty owner insert own shop"
    ON public.beauty_shop_profiles FOR INSERT
    TO authenticated
    WITH CHECK (owner_id = auth.uid());

DROP POLICY IF EXISTS "Beauty owner update own shop" ON public.beauty_shop_profiles;
CREATE POLICY "Beauty owner update own shop"
    ON public.beauty_shop_profiles FOR UPDATE
    TO authenticated
    USING (owner_id = auth.uid())
    WITH CHECK (owner_id = auth.uid());

DROP POLICY IF EXISTS "Beauty owner select own members" ON public.beauty_members;
CREATE POLICY "Beauty owner select own members"
    ON public.beauty_members FOR SELECT
    TO authenticated
    USING (owner_id = auth.uid());

DROP POLICY IF EXISTS "Beauty owner insert own members" ON public.beauty_members;
CREATE POLICY "Beauty owner insert own members"
    ON public.beauty_members FOR INSERT
    TO authenticated
    WITH CHECK (owner_id = auth.uid() AND balance_cents = 0);

DROP POLICY IF EXISTS "Beauty owner select own ledger" ON public.beauty_ledger_entries;
CREATE POLICY "Beauty owner select own ledger"
    ON public.beauty_ledger_entries FOR SELECT
    TO authenticated
    USING (owner_id = auth.uid());

-- ============================================================================
-- 4. 核心 RPC 事务函数（全部带 beauty_ 前缀且强制绑定 auth.uid()）
-- ============================================================================

CREATE OR REPLACE FUNCTION public.beauty_health_check()
RETURNS JSONB
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT jsonb_build_object('ok', true, 'app', 'beauty_ledger', 'ts', now());
$$;

GRANT EXECUTE ON FUNCTION public.beauty_health_check() TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.beauty_get_or_create_shop_profile(
    p_default_name TEXT DEFAULT '我的美业门店'
)
RETURNS public.beauty_shop_profiles
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_owner_id UUID := auth.uid();
    v_profile public.beauty_shop_profiles%ROWTYPE;
    v_name TEXT := trim(coalesce(p_default_name, ''));
BEGIN
    IF v_owner_id IS NULL THEN
        RAISE EXCEPTION '未授权访问：请先登录账号';
    END IF;

    IF v_name = '' THEN
        v_name := '我的美业门店';
    END IF;

    INSERT INTO public.beauty_shop_profiles (owner_id, shop_name)
    VALUES (v_owner_id, v_name)
    ON CONFLICT (owner_id) DO NOTHING;

    SELECT * INTO v_profile
    FROM public.beauty_shop_profiles
    WHERE owner_id = v_owner_id;

    RETURN v_profile;
END;
$$;

CREATE OR REPLACE FUNCTION public.beauty_update_shop_name(p_shop_name TEXT)
RETURNS public.beauty_shop_profiles
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_owner_id UUID := auth.uid();
    v_name TEXT := trim(coalesce(p_shop_name, ''));
    v_profile public.beauty_shop_profiles%ROWTYPE;
BEGIN
    IF v_owner_id IS NULL THEN
        RAISE EXCEPTION '未授权操作：请先登录';
    END IF;

    IF v_name = '' THEN
        RAISE EXCEPTION '门店名称不能为空';
    END IF;

    INSERT INTO public.beauty_shop_profiles (owner_id, shop_name)
    VALUES (v_owner_id, v_name)
    ON CONFLICT (owner_id) DO UPDATE
    SET shop_name = EXCLUDED.shop_name
    RETURNING * INTO v_profile;

    RETURN v_profile;
END;
$$;

CREATE OR REPLACE FUNCTION public.beauty_search_members(p_query TEXT)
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
    v_owner_id UUID := auth.uid();
    v_q TEXT := trim(coalesce(p_query, ''));
BEGIN
    IF v_owner_id IS NULL THEN
        RAISE EXCEPTION '未授权访问：请先登录账号';
    END IF;

    IF v_q = '' THEN
        RETURN QUERY
        SELECT m.id, m.name, m.phone, m.balance_cents, m.note, m.created_at, m.updated_at
        FROM public.beauty_members m
        WHERE m.owner_id = v_owner_id
        ORDER BY m.updated_at DESC
        LIMIT 50;
    ELSE
        RETURN QUERY
        SELECT m.id, m.name, m.phone, m.balance_cents, m.note, m.created_at, m.updated_at
        FROM public.beauty_members m
        WHERE m.owner_id = v_owner_id
          AND (
              m.phone = v_q
              OR right(m.phone, 4) = v_q
              OR m.phone ILIKE '%' || v_q || '%'
              OR m.name ILIKE '%' || v_q || '%'
          )
        ORDER BY
            CASE WHEN m.phone = v_q THEN 0
                 WHEN right(m.phone, 4) = v_q THEN 1
                 ELSE 2 END,
            m.updated_at DESC
        LIMIT 50;
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.beauty_update_member_profile(
    p_member_id UUID,
    p_name TEXT,
    p_phone TEXT,
    p_note TEXT DEFAULT ''
)
RETURNS public.beauty_members
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_owner_id UUID := auth.uid();
    v_updated public.beauty_members%ROWTYPE;
BEGIN
    IF v_owner_id IS NULL THEN
        RAISE EXCEPTION '未授权操作：请先登录';
    END IF;

    UPDATE public.beauty_members
    SET name = trim(p_name),
        phone = trim(p_phone),
        note = coalesce(p_note, '')
    WHERE id = p_member_id
      AND owner_id = v_owner_id
    RETURNING * INTO v_updated;

    IF NOT FOUND THEN
        RAISE EXCEPTION '未找到指定会员或无权操作';
    END IF;

    RETURN v_updated;
END;
$$;

CREATE OR REPLACE FUNCTION public.beauty_record_transaction(
    p_request_id TEXT,
    p_member_id UUID,
    p_entry_type TEXT,
    p_amount_cents BIGINT,
    p_payment_channel TEXT,
    p_note TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_owner_id UUID := auth.uid();
    v_existing public.beauty_ledger_entries%ROWTYPE;
    v_member public.beauty_members%ROWTYPE;
    v_signed_amount BIGINT;
    v_new_balance BIGINT;
    v_new_entry public.beauty_ledger_entries%ROWTYPE;
BEGIN
    IF v_owner_id IS NULL THEN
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

    SELECT * INTO v_existing
    FROM public.beauty_ledger_entries
    WHERE owner_id = v_owner_id
      AND request_id = p_request_id;

    IF FOUND THEN
        SELECT * INTO v_member
        FROM public.beauty_members
        WHERE id = v_existing.member_id
          AND owner_id = v_owner_id;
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

    SELECT * INTO v_member
    FROM public.beauty_members
    WHERE id = p_member_id
      AND owner_id = v_owner_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION '未找到指定会员或无权操作';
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

    UPDATE public.beauty_members
    SET balance_cents = v_new_balance
    WHERE id = p_member_id
      AND owner_id = v_owner_id;

    INSERT INTO public.beauty_ledger_entries (
        owner_id, request_id, member_id, entry_type, amount_cents,
        balance_after_cents, payment_channel, operator_id, note
    )
    VALUES (
        v_owner_id, p_request_id, p_member_id, p_entry_type, v_signed_amount,
        v_new_balance, p_payment_channel, v_owner_id, coalesce(p_note, '')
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

CREATE OR REPLACE FUNCTION public.beauty_reverse_ledger_entry(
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
    v_owner_id UUID := auth.uid();
    v_existing public.beauty_ledger_entries%ROWTYPE;
    v_target public.beauty_ledger_entries%ROWTYPE;
    v_member public.beauty_members%ROWTYPE;
    v_reverse_amount BIGINT;
    v_new_balance BIGINT;
    v_new_entry public.beauty_ledger_entries%ROWTYPE;
BEGIN
    IF v_owner_id IS NULL THEN
        RAISE EXCEPTION '未授权操作：请先登录';
    END IF;

    IF trim(coalesce(p_request_id, '')) = '' THEN
        RAISE EXCEPTION '缺少幂等请求标识 request_id';
    END IF;

    SELECT * INTO v_existing
    FROM public.beauty_ledger_entries
    WHERE owner_id = v_owner_id
      AND request_id = p_request_id;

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
    FROM public.beauty_ledger_entries
    WHERE id = p_target_entry_id
      AND owner_id = v_owner_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION '目标流水不存在或无权操作';
    END IF;

    IF v_target.entry_type = 'void_reversal' THEN
        RAISE EXCEPTION '冲正流水本身不能再次被冲正';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.beauty_ledger_entries
        WHERE reversed_entry_id = p_target_entry_id
          AND owner_id = v_owner_id
    ) THEN
        RAISE EXCEPTION '该笔流水已被撤销，请勿重复冲正';
    END IF;

    SELECT * INTO v_member
    FROM public.beauty_members
    WHERE id = v_target.member_id
      AND owner_id = v_owner_id
    FOR UPDATE;

    v_reverse_amount := -v_target.amount_cents;
    v_new_balance := v_member.balance_cents + v_reverse_amount;

    IF v_new_balance < 0 THEN
        RAISE EXCEPTION '冲正后会员余额将变为负数（% 分），说明部分充值已被消费，请先处理后续消费流水', v_new_balance;
    END IF;

    UPDATE public.beauty_members
    SET balance_cents = v_new_balance
    WHERE id = v_member.id
      AND owner_id = v_owner_id;

    INSERT INTO public.beauty_ledger_entries (
        owner_id, request_id, member_id, entry_type, amount_cents,
        balance_after_cents, payment_channel, reversed_entry_id, operator_id, note
    )
    VALUES (
        v_owner_id, p_request_id, v_member.id, 'void_reversal', v_reverse_amount,
        v_new_balance, 'reversal', p_target_entry_id, v_owner_id, coalesce(p_note, '红字冲正')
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
