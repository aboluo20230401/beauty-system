-- ============================================================================
-- 0002_staff_and_security.sql
-- 美业通 v1.1 — 员工管理、6 位动态邀请码审批、离职秒级移除与数据库级防作恶护栏
--
-- 向下兼容 0001_init_barbershop_ledger.sql，全部使用 beauty_* 独立前缀，不触碰其他项目。
-- ============================================================================

-- ============================================================================
-- 1. 辅助函数：生成 6 位防混淆门店邀请码（剔除 0/O/1/I/L）& 手机号脱敏
-- ============================================================================
CREATE OR REPLACE FUNCTION public.beauty_generate_join_code()
RETURNS TEXT
LANGUAGE plpgsql
AS $$
DECLARE
    v_chars CONSTANT TEXT := '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
    v_code TEXT := '';
    v_i INT;
    v_idx INT;
BEGIN
    LOOP
        v_code := '';
        FOR v_i IN 1..6 LOOP
            v_idx := 1 + floor(random() * length(v_chars))::INT;
            v_code := v_code || substr(v_chars, v_idx, 1);
        END LOOP;
        EXIT WHEN NOT EXISTS (
            SELECT 1 FROM public.beauty_shop_profiles WHERE join_code = v_code
        );
    END LOOP;
    RETURN v_code;
END;
$$;

CREATE OR REPLACE FUNCTION public.beauty_mask_phone(p_phone TEXT)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_p TEXT := trim(coalesce(p_phone, ''));
    v_len INT := char_length(v_p);
BEGIN
    IF v_len = 11 THEN
        RETURN substr(v_p, 1, 3) || '****' || substr(v_p, 8, 4);
    ELSIF v_len >= 7 THEN
        RETURN substr(v_p, 1, 2) || '****' || right(v_p, 4);
    ELSE
        RETURN v_p;
    END IF;
END;
$$;

-- ============================================================================
-- 2. 扩展门店配置表 & 流水操作人姓名 & 新建员工成员表
-- ============================================================================
ALTER TABLE public.beauty_shop_profiles
    ADD COLUMN IF NOT EXISTS join_code TEXT,
    ADD COLUMN IF NOT EXISTS staff_max_amount_cents BIGINT NOT NULL DEFAULT 200000;

-- 为已存在的门店回填唯一 6 位邀请码
UPDATE public.beauty_shop_profiles
SET join_code = public.beauty_generate_join_code()
WHERE join_code IS NULL OR trim(join_code) = '';

ALTER TABLE public.beauty_shop_profiles
    ALTER COLUMN join_code SET DEFAULT public.beauty_generate_join_code(),
    ALTER COLUMN join_code SET NOT NULL;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'chk_beauty_shop_staff_max_amount'
    ) THEN
        ALTER TABLE public.beauty_shop_profiles
            ADD CONSTRAINT chk_beauty_shop_staff_max_amount
            CHECK (staff_max_amount_cents >= 0);
    END IF;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS idx_beauty_shop_profiles_join_code
    ON public.beauty_shop_profiles (join_code);

-- 流水表记录操作人实名快照（员工离职移除后历史流水永保留）
ALTER TABLE public.beauty_ledger_entries
    ADD COLUMN IF NOT EXISTS operator_name TEXT NOT NULL DEFAULT '';

-- 门店员工表（status: pending 待老板审核 / active 在职 / removed 已移除秒级失效）
CREATE TABLE IF NOT EXISTS public.beauty_shop_staff (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    shop_owner_id UUID NOT NULL REFERENCES public.beauty_shop_profiles(owner_id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    email TEXT NOT NULL DEFAULT '',
    display_name TEXT NOT NULL CHECK (char_length(trim(display_name)) > 0),
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'active', 'removed')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    approved_at TIMESTAMPTZ,
    removed_at TIMESTAMPTZ,
    CONSTRAINT uq_beauty_shop_staff_shop_user UNIQUE (shop_owner_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_beauty_shop_staff_user
    ON public.beauty_shop_staff (user_id, status);
CREATE INDEX IF NOT EXISTS idx_beauty_shop_staff_owner
    ON public.beauty_shop_staff (shop_owner_id, status, created_at DESC);

ALTER TABLE public.beauty_shop_staff ENABLE ROW LEVEL SECURITY;

-- 员工表不开放客户端直接写操作，全部经由 SECURITY DEFINER RPC 控制
DROP POLICY IF EXISTS "Beauty staff owner or self select" ON public.beauty_shop_staff;
CREATE POLICY "Beauty staff owner or self select"
    ON public.beauty_shop_staff FOR SELECT
    TO authenticated
    USING (shop_owner_id = auth.uid() OR user_id = auth.uid());

-- ============================================================================
-- 3. 实时权限解析函数：每次调用查库，离职移除 0.1 秒生效，不等 JWT 过期
-- ============================================================================
CREATE OR REPLACE FUNCTION public.beauty_resolve_active_context()
RETURNS TABLE (
    shop_owner_id UUID,
    role TEXT,
    display_name TEXT,
    shop_name TEXT,
    join_code TEXT,
    staff_max_amount_cents BIGINT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_shop public.beauty_shop_profiles%ROWTYPE;
    v_staff public.beauty_shop_staff%ROWTYPE;
BEGIN
    IF v_uid IS NULL THEN
        RETURN;
    END IF;

    -- 1. 优先判定是否为门店老板
    SELECT * INTO v_shop
    FROM public.beauty_shop_profiles
    WHERE owner_id = v_uid;

    IF FOUND THEN
        RETURN QUERY SELECT
            v_shop.owner_id,
            'owner'::TEXT,
            '老板'::TEXT,
            v_shop.shop_name,
            v_shop.join_code,
            v_shop.staff_max_amount_cents;
        RETURN;
    END IF;

    -- 2. 判定是否为在职员工（严格校验 status = 'active'）
    SELECT * INTO v_staff
    FROM public.beauty_shop_staff
    WHERE user_id = v_uid
      AND status = 'active'
    ORDER BY approved_at DESC NULLS LAST, created_at DESC
    LIMIT 1;

    IF FOUND THEN
        SELECT * INTO v_shop
        FROM public.beauty_shop_profiles
        WHERE owner_id = v_staff.shop_owner_id;

        IF FOUND THEN
            -- 注意：员工侧绝不返回 join_code
            RETURN QUERY SELECT
                v_shop.owner_id,
                'staff'::TEXT,
                v_staff.display_name,
                v_shop.shop_name,
                ''::TEXT,
                v_shop.staff_max_amount_cents;
            RETURN;
        END IF;
    END IF;
END;
$$;

-- ============================================================================
-- 4. 工作区状态查询、员工申请加入、老板审批/移除/重置邀请码/设置限额 RPC
-- ============================================================================

-- 函数：查询当前登录账号的角色与工作区状态（owner / staff_active / staff_pending / staff_removed / unassigned）
CREATE OR REPLACE FUNCTION public.beauty_get_workspace_status()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_shop public.beauty_shop_profiles%ROWTYPE;
    v_staff public.beauty_shop_staff%ROWTYPE;
    v_pending_count INT := 0;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION '未授权访问：请先登录账号';
    END IF;

    -- 老板
    SELECT * INTO v_shop
    FROM public.beauty_shop_profiles
    WHERE owner_id = v_uid;

    IF FOUND THEN
        SELECT count(*)::INT INTO v_pending_count
        FROM public.beauty_shop_staff
        WHERE shop_owner_id = v_uid AND status = 'pending';

        RETURN jsonb_build_object(
            'status', 'owner',
            'role', 'owner',
            'shop_owner_id', v_shop.owner_id,
            'shop_name', v_shop.shop_name,
            'display_name', '老板',
            'join_code', v_shop.join_code,
            'staff_max_amount_cents', v_shop.staff_max_amount_cents,
            'pending_staff_count', v_pending_count
        );
    END IF;

    -- 在职员工
    SELECT * INTO v_staff
    FROM public.beauty_shop_staff
    WHERE user_id = v_uid AND status = 'active'
    ORDER BY approved_at DESC NULLS LAST
    LIMIT 1;

    IF FOUND THEN
        SELECT * INTO v_shop
        FROM public.beauty_shop_profiles
        WHERE owner_id = v_staff.shop_owner_id;

        RETURN jsonb_build_object(
            'status', 'staff_active',
            'role', 'staff',
            'shop_owner_id', v_shop.owner_id,
            'shop_name', v_shop.shop_name,
            'display_name', v_staff.display_name,
            'join_code', '',
            'staff_max_amount_cents', v_shop.staff_max_amount_cents,
            'pending_staff_count', 0
        );
    END IF;

    -- 待审核员工
    SELECT * INTO v_staff
    FROM public.beauty_shop_staff
    WHERE user_id = v_uid AND status = 'pending'
    ORDER BY created_at DESC
    LIMIT 1;

    IF FOUND THEN
        SELECT * INTO v_shop
        FROM public.beauty_shop_profiles
        WHERE owner_id = v_staff.shop_owner_id;

        RETURN jsonb_build_object(
            'status', 'staff_pending',
            'role', 'staff',
            'shop_owner_id', v_shop.owner_id,
            'shop_name', v_shop.shop_name,
            'display_name', v_staff.display_name,
            'join_code', '',
            'staff_max_amount_cents', v_shop.staff_max_amount_cents,
            'pending_staff_count', 0
        );
    END IF;

    -- 曾被移除的员工
    SELECT * INTO v_staff
    FROM public.beauty_shop_staff
    WHERE user_id = v_uid AND status = 'removed'
    ORDER BY removed_at DESC NULLS LAST, created_at DESC
    LIMIT 1;

    IF FOUND THEN
        SELECT * INTO v_shop
        FROM public.beauty_shop_profiles
        WHERE owner_id = v_staff.shop_owner_id;

        RETURN jsonb_build_object(
            'status', 'staff_removed',
            'role', 'staff',
            'shop_owner_id', v_shop.owner_id,
            'shop_name', coalesce(v_shop.shop_name, ''),
            'display_name', v_staff.display_name,
            'join_code', '',
            'staff_max_amount_cents', 0,
            'pending_staff_count', 0
        );
    END IF;

    RETURN jsonb_build_object(
        'status', 'unassigned',
        'role', 'none',
        'shop_owner_id', '',
        'shop_name', '',
        'display_name', '',
        'join_code', '',
        'staff_max_amount_cents', 0,
        'pending_staff_count', 0
    );
END;
$$;

-- 函数：员工凭 6 位邀请码申请加入门店（进入 pending 待老板审核）
CREATE OR REPLACE FUNCTION public.beauty_request_join_shop(
    p_join_code TEXT,
    p_display_name TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_email TEXT := '';
    v_code TEXT := upper(trim(coalesce(p_join_code, '')));
    v_name TEXT := trim(coalesce(p_display_name, ''));
    v_shop public.beauty_shop_profiles%ROWTYPE;
    v_existing public.beauty_shop_staff%ROWTYPE;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION '未授权操作：请先登录账号';
    END IF;

    IF v_code = '' OR char_length(v_code) <> 6 THEN
        RAISE EXCEPTION '请输入 6 位门店邀请码';
    END IF;

    IF v_name = '' THEN
        RAISE EXCEPTION '请输入员工姓名';
    END IF;

    IF EXISTS (SELECT 1 FROM public.beauty_shop_profiles WHERE owner_id = v_uid) THEN
        RAISE EXCEPTION '当前邮箱已是门店老板账号，请使用其他邮箱作为员工账号加入';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.beauty_shop_staff
        WHERE user_id = v_uid AND status = 'active'
    ) THEN
        RAISE EXCEPTION '当前账号已是某门店在职员工，不可同时加入多家门店';
    END IF;

    SELECT * INTO v_shop
    FROM public.beauty_shop_profiles
    WHERE join_code = v_code;

    IF NOT FOUND THEN
        RAISE EXCEPTION '邀请码无效或已刷新，请向老板索取最新 6 位邀请码';
    END IF;

    SELECT coalesce(u.email, '') INTO v_email
    FROM auth.users u
    WHERE u.id = v_uid;

    SELECT * INTO v_existing
    FROM public.beauty_shop_staff
    WHERE shop_owner_id = v_shop.owner_id
      AND user_id = v_uid;

    IF FOUND THEN
        IF v_existing.status = 'removed' THEN
            RAISE EXCEPTION '您已被「%」移除，无法使用邀请码重新加入，请联系老板处理', v_shop.shop_name;
        ELSIF v_existing.status = 'pending' THEN
            UPDATE public.beauty_shop_staff
            SET display_name = v_name, email = v_email
            WHERE id = v_existing.id;
            RETURN jsonb_build_object(
                'status', 'staff_pending',
                'shop_name', v_shop.shop_name,
                'display_name', v_name
            );
        END IF;
    END IF;

    INSERT INTO public.beauty_shop_staff (
        shop_owner_id, user_id, email, display_name, status
    )
    VALUES (
        v_shop.owner_id, v_uid, v_email, v_name, 'pending'
    );

    RETURN jsonb_build_object(
        'status', 'staff_pending',
        'shop_name', v_shop.shop_name,
        'display_name', v_name
    );
END;
$$;

-- 函数：老板查看本店员工列表（待审核 / 在职 / 已移除）
CREATE OR REPLACE FUNCTION public.beauty_list_staff()
RETURNS TABLE (
    id UUID,
    user_id UUID,
    email TEXT,
    display_name TEXT,
    status TEXT,
    created_at TIMESTAMPTZ,
    approved_at TIMESTAMPTZ,
    removed_at TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
BEGIN
    IF v_uid IS NULL OR NOT EXISTS (
        SELECT 1 FROM public.beauty_shop_profiles WHERE owner_id = v_uid
    ) THEN
        RAISE EXCEPTION '权限不足：仅门店老板可管理员工';
    END IF;

    RETURN QUERY
    SELECT s.id, s.user_id, s.email, s.display_name, s.status,
           s.created_at, s.approved_at, s.removed_at
    FROM public.beauty_shop_staff s
    WHERE s.shop_owner_id = v_uid
    ORDER BY
        CASE s.status
            WHEN 'pending' THEN 0
            WHEN 'active' THEN 1
            ELSE 2
        END,
        s.created_at DESC;
END;
$$;

-- 函数：老板审核通过员工申请
CREATE OR REPLACE FUNCTION public.beauty_approve_staff(p_staff_id UUID)
RETURNS public.beauty_shop_staff
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_row public.beauty_shop_staff%ROWTYPE;
BEGIN
    IF v_uid IS NULL OR NOT EXISTS (
        SELECT 1 FROM public.beauty_shop_profiles WHERE owner_id = v_uid
    ) THEN
        RAISE EXCEPTION '权限不足：仅门店老板可审核员工';
    END IF;

    UPDATE public.beauty_shop_staff
    SET status = 'active',
        approved_at = now(),
        removed_at = NULL
    WHERE id = p_staff_id
      AND shop_owner_id = v_uid
      AND status = 'pending'
    RETURNING * INTO v_row;

    IF NOT FOUND THEN
        RAISE EXCEPTION '未找到待审核的员工申请';
    END IF;

    RETURN v_row;
END;
$$;

-- 函数：老板移除/删除离职员工（0.1 秒数据库级生效，保留历史流水审计记录）
CREATE OR REPLACE FUNCTION public.beauty_remove_staff(p_staff_id UUID)
RETURNS public.beauty_shop_staff
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_row public.beauty_shop_staff%ROWTYPE;
BEGIN
    IF v_uid IS NULL OR NOT EXISTS (
        SELECT 1 FROM public.beauty_shop_profiles WHERE owner_id = v_uid
    ) THEN
        RAISE EXCEPTION '权限不足：仅门店老板可移除员工';
    END IF;

    UPDATE public.beauty_shop_staff
    SET status = 'removed',
        removed_at = now()
    WHERE id = p_staff_id
      AND shop_owner_id = v_uid
      AND status IN ('active', 'pending')
    RETURNING * INTO v_row;

    IF NOT FOUND THEN
        RAISE EXCEPTION '未找到可移除的员工记录';
    END IF;

    RETURN v_row;
END;
$$;

-- 函数：老板一键刷新 6 位门店邀请码（离职防旧码重入）
CREATE OR REPLACE FUNCTION public.beauty_rotate_join_code()
RETURNS public.beauty_shop_profiles
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_profile public.beauty_shop_profiles%ROWTYPE;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION '未授权操作：请先登录';
    END IF;

    UPDATE public.beauty_shop_profiles
    SET join_code = public.beauty_generate_join_code()
    WHERE owner_id = v_uid
    RETURNING * INTO v_profile;

    IF NOT FOUND THEN
        RAISE EXCEPTION '权限不足：仅门店老板可刷新邀请码';
    END IF;

    RETURN v_profile;
END;
$$;

-- 函数：老板更新门店名称与员工单笔限额（单位：分，0 表示不限制）
CREATE OR REPLACE FUNCTION public.beauty_update_shop_settings(
    p_shop_name TEXT,
    p_staff_max_amount_cents BIGINT
)
RETURNS public.beauty_shop_profiles
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_name TEXT := trim(coalesce(p_shop_name, ''));
    v_profile public.beauty_shop_profiles%ROWTYPE;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION '未授权操作：请先登录';
    END IF;

    IF v_name = '' THEN
        RAISE EXCEPTION '门店名称不能为空';
    END IF;

    IF p_staff_max_amount_cents IS NULL OR p_staff_max_amount_cents < 0 THEN
        RAISE EXCEPTION '单笔限额不能为负数';
    END IF;

    UPDATE public.beauty_shop_profiles
    SET shop_name = v_name,
        staff_max_amount_cents = p_staff_max_amount_cents
    WHERE owner_id = v_uid
    RETURNING * INTO v_profile;

    IF NOT FOUND THEN
        RAISE EXCEPTION '权限不足：仅门店老板可修改门店设置';
    END IF;

    RETURN v_profile;
END;
$$;

-- ============================================================================
-- 5. 升级业务 RPC：强制按角色执行最小权限、脱敏防偷客源、限额护栏与秒级移除拦截
-- ============================================================================

-- 函数：新建会员（老板与在职员工均可调；员工建档返回脱敏手机号）
CREATE OR REPLACE FUNCTION public.beauty_create_member(
    p_name TEXT,
    p_phone TEXT,
    p_note TEXT DEFAULT ''
)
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
    v_ctx RECORD;
    v_new public.beauty_members%ROWTYPE;
BEGIN
    SELECT * INTO v_ctx FROM public.beauty_resolve_active_context();
    IF NOT FOUND THEN
        RAISE EXCEPTION 'STAFF_REMOVED: 您的账号无权访问门店或已被移除，请重新登录';
    END IF;

    INSERT INTO public.beauty_members (
        owner_id, name, phone, balance_cents, note
    )
    VALUES (
        v_ctx.shop_owner_id, trim(p_name), trim(p_phone), 0, coalesce(p_note, '')
    )
    RETURNING * INTO v_new;

    RETURN QUERY SELECT
        v_new.id,
        v_new.name,
        CASE WHEN v_ctx.role = 'owner' THEN v_new.phone
             ELSE public.beauty_mask_phone(v_new.phone) END,
        v_new.balance_cents,
        v_new.note,
        v_new.created_at,
        v_new.updated_at;
END;
$$;

-- 函数：搜索会员（老板可看全量与完整号；员工必须输入>=2字精准搜索且强制脱敏防拖库）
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
    v_ctx RECORD;
    v_q TEXT := trim(coalesce(p_query, ''));
BEGIN
    SELECT * INTO v_ctx FROM public.beauty_resolve_active_context();
    IF NOT FOUND THEN
        RAISE EXCEPTION 'STAFF_REMOVED: 您的账号无权访问门店或已被移除，请重新登录';
    END IF;

    IF v_q = '' THEN
        -- 员工空搜索不返回全店客户名单，防止拖库抄号
        IF v_ctx.role <> 'owner' THEN
            RETURN;
        END IF;
        RETURN QUERY
        SELECT m.id, m.name, m.phone, m.balance_cents, m.note, m.created_at, m.updated_at
        FROM public.beauty_members m
        WHERE m.owner_id = v_ctx.shop_owner_id
        ORDER BY m.updated_at DESC
        LIMIT 50;
    ELSE
        -- 员工至少输入 2 位才允许模糊匹配，且返回条数收紧为 10 条、手机号强制脱敏
        IF v_ctx.role <> 'owner' AND char_length(v_q) < 2 THEN
            RETURN;
        END IF;

        RETURN QUERY
        SELECT
            m.id,
            m.name,
            CASE WHEN v_ctx.role = 'owner' THEN m.phone
                 ELSE public.beauty_mask_phone(m.phone) END,
            m.balance_cents,
            m.note,
            m.created_at,
            m.updated_at
        FROM public.beauty_members m
        WHERE m.owner_id = v_ctx.shop_owner_id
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
        LIMIT CASE WHEN v_ctx.role = 'owner' THEN 50 ELSE 10 END;
    END IF;
END;
$$;

-- 函数：修改会员资料（严格仅老板可调）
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
    v_ctx RECORD;
    v_updated public.beauty_members%ROWTYPE;
BEGIN
    SELECT * INTO v_ctx FROM public.beauty_resolve_active_context();
    IF NOT FOUND THEN
        RAISE EXCEPTION 'STAFF_REMOVED: 您的账号无权访问门店或已被移除，请重新登录';
    END IF;

    IF v_ctx.role <> 'owner' THEN
        RAISE EXCEPTION '权限不足：仅门店老板可修改会员资料';
    END IF;

    UPDATE public.beauty_members
    SET name = trim(p_name),
        phone = trim(p_phone),
        note = coalesce(p_note, '')
    WHERE id = p_member_id
      AND owner_id = v_ctx.shop_owner_id
    RETURNING * INTO v_updated;

    IF NOT FOUND THEN
        RAISE EXCEPTION '未找到指定会员或无权操作';
    END IF;

    RETURN v_updated;
END;
$$;

-- 函数：原子充值与消费扣款（校验实时在职状态 + 员工单笔限额护栏 + 写入操作人实名）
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
    v_uid UUID := auth.uid();
    v_ctx RECORD;
    v_existing public.beauty_ledger_entries%ROWTYPE;
    v_member public.beauty_members%ROWTYPE;
    v_signed_amount BIGINT;
    v_new_balance BIGINT;
    v_new_entry public.beauty_ledger_entries%ROWTYPE;
BEGIN
    SELECT * INTO v_ctx FROM public.beauty_resolve_active_context();
    IF NOT FOUND THEN
        RAISE EXCEPTION 'STAFF_REMOVED: 您的账号无权访问门店或已被移除，请重新登录';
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

    -- 员工单笔金额上限护栏（0 表示不限）
    IF v_ctx.role <> 'owner'
       AND v_ctx.staff_max_amount_cents > 0
       AND p_amount_cents > v_ctx.staff_max_amount_cents THEN
        RAISE EXCEPTION '单笔金额超出员工操作限额（上限 ¥%），请联系老板亲自操作',
            to_char(v_ctx.staff_max_amount_cents / 100.0, 'FM999999990.00');
    END IF;

    -- 幂等检查
    SELECT * INTO v_existing
    FROM public.beauty_ledger_entries
    WHERE owner_id = v_ctx.shop_owner_id
      AND request_id = p_request_id;

    IF FOUND THEN
        SELECT * INTO v_member
        FROM public.beauty_members
        WHERE id = v_existing.member_id
          AND owner_id = v_ctx.shop_owner_id;
        RETURN jsonb_build_object(
            'duplicated', true,
            'entry_id', v_existing.id,
            'member_id', v_existing.member_id,
            'member_name', v_member.name,
            'amount_cents', v_existing.amount_cents,
            'balance_after_cents', v_existing.balance_after_cents,
            'operator_name', v_existing.operator_name,
            'created_at', v_existing.created_at
        );
    END IF;

    SELECT * INTO v_member
    FROM public.beauty_members
    WHERE id = p_member_id
      AND owner_id = v_ctx.shop_owner_id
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
      AND owner_id = v_ctx.shop_owner_id;

    INSERT INTO public.beauty_ledger_entries (
        owner_id, request_id, member_id, entry_type, amount_cents,
        balance_after_cents, payment_channel, operator_id, operator_name, note
    )
    VALUES (
        v_ctx.shop_owner_id, p_request_id, p_member_id, p_entry_type, v_signed_amount,
        v_new_balance, p_payment_channel, v_uid, v_ctx.display_name, coalesce(p_note, '')
    )
    RETURNING * INTO v_new_entry;

    RETURN jsonb_build_object(
        'duplicated', false,
        'entry_id', v_new_entry.id,
        'member_id', v_member.id,
        'member_name', v_member.name,
        'amount_cents', v_new_entry.amount_cents,
        'balance_after_cents', v_new_balance,
        'operator_name', v_new_entry.operator_name,
        'created_at', v_new_entry.created_at
    );
END;
$$;

-- 函数：红字冲正（严格仅老板可执行）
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
    v_uid UUID := auth.uid();
    v_ctx RECORD;
    v_existing public.beauty_ledger_entries%ROWTYPE;
    v_target public.beauty_ledger_entries%ROWTYPE;
    v_member public.beauty_members%ROWTYPE;
    v_reverse_amount BIGINT;
    v_new_balance BIGINT;
    v_new_entry public.beauty_ledger_entries%ROWTYPE;
BEGIN
    SELECT * INTO v_ctx FROM public.beauty_resolve_active_context();
    IF NOT FOUND THEN
        RAISE EXCEPTION 'STAFF_REMOVED: 您的账号无权访问门店或已被移除，请重新登录';
    END IF;

    IF v_ctx.role <> 'owner' THEN
        RAISE EXCEPTION '权限不足：仅门店老板可执行红字冲正';
    END IF;

    IF trim(coalesce(p_request_id, '')) = '' THEN
        RAISE EXCEPTION '缺少幂等请求标识 request_id';
    END IF;

    SELECT * INTO v_existing
    FROM public.beauty_ledger_entries
    WHERE owner_id = v_ctx.shop_owner_id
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
      AND owner_id = v_ctx.shop_owner_id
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
          AND owner_id = v_ctx.shop_owner_id
    ) THEN
        RAISE EXCEPTION '该笔流水已被撤销，请勿重复冲正';
    END IF;

    SELECT * INTO v_member
    FROM public.beauty_members
    WHERE id = v_target.member_id
      AND owner_id = v_ctx.shop_owner_id
    FOR UPDATE;

    v_reverse_amount := -v_target.amount_cents;
    v_new_balance := v_member.balance_cents + v_reverse_amount;

    IF v_new_balance < 0 THEN
        RAISE EXCEPTION '冲正后会员余额将变为负数（% 分），说明部分充值已被消费，请先处理后续消费流水', v_new_balance;
    END IF;

    UPDATE public.beauty_members
    SET balance_cents = v_new_balance
    WHERE id = v_member.id
      AND owner_id = v_ctx.shop_owner_id;

    INSERT INTO public.beauty_ledger_entries (
        owner_id, request_id, member_id, entry_type, amount_cents,
        balance_after_cents, payment_channel, reversed_entry_id, operator_id, operator_name, note
    )
    VALUES (
        v_ctx.shop_owner_id, p_request_id, v_member.id, 'void_reversal', v_reverse_amount,
        v_new_balance, 'reversal', p_target_entry_id, v_uid, v_ctx.display_name, coalesce(p_note, '红字冲正')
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

-- 函数：查询流水（老板看全店全量+完整手机号；员工仅看本人经手流水+脱敏手机号）
CREATE OR REPLACE FUNCTION public.beauty_list_ledger_entries(
    p_start TIMESTAMPTZ DEFAULT NULL,
    p_end TIMESTAMPTZ DEFAULT NULL,
    p_member_id UUID DEFAULT NULL,
    p_limit INT DEFAULT 200
)
RETURNS TABLE (
    id UUID,
    request_id TEXT,
    member_id UUID,
    member_name TEXT,
    member_phone TEXT,
    entry_type TEXT,
    amount_cents BIGINT,
    balance_after_cents BIGINT,
    payment_channel TEXT,
    reversed_entry_id UUID,
    operator_id UUID,
    operator_name TEXT,
    note TEXT,
    created_at TIMESTAMPTZ,
    is_reversed BOOLEAN
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_ctx RECORD;
BEGIN
    SELECT * INTO v_ctx FROM public.beauty_resolve_active_context();
    IF NOT FOUND THEN
        RAISE EXCEPTION 'STAFF_REMOVED: 您的账号无权访问门店或已被移除，请重新登录';
    END IF;

    RETURN QUERY
    SELECT
        e.id,
        e.request_id,
        e.member_id,
        m.name AS member_name,
        CASE WHEN v_ctx.role = 'owner' THEN m.phone
             ELSE public.beauty_mask_phone(m.phone) END AS member_phone,
        e.entry_type,
        e.amount_cents,
        e.balance_after_cents,
        e.payment_channel,
        e.reversed_entry_id,
        e.operator_id,
        coalesce(nullif(e.operator_name, ''), CASE WHEN e.operator_id = e.owner_id THEN '老板' ELSE '店员' END) AS operator_name,
        e.note,
        e.created_at,
        EXISTS (
            SELECT 1 FROM public.beauty_ledger_entries r
            WHERE r.reversed_entry_id = e.id
              AND r.owner_id = v_ctx.shop_owner_id
        ) AS is_reversed
    FROM public.beauty_ledger_entries e
    JOIN public.beauty_members m
      ON m.id = e.member_id AND m.owner_id = e.owner_id
    WHERE e.owner_id = v_ctx.shop_owner_id
      AND (v_ctx.role = 'owner' OR e.operator_id = v_uid)
      AND (p_start IS NULL OR e.created_at >= p_start)
      AND (p_end IS NULL OR e.created_at < p_end)
      AND (p_member_id IS NULL OR e.member_id = p_member_id)
    ORDER BY e.created_at DESC
    LIMIT greatest(1, least(coalesce(p_limit, 200), 1000));
END;
$$;
