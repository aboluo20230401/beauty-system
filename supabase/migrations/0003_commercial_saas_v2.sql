-- ============================================================================
-- 0003_commercial_saas_v2.sql
-- 美业通 v2.0 — 收费授权体系 + 真实姓名/11位手机号登录 + 分层找回密码 + 平台超管后台
--
-- 向下兼容 0001 & 0002，全部采用 beauty_* 独立前缀，不触碰同库其他项目。
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto" WITH SCHEMA extensions;

-- ============================================================================
-- 1. 平台超管白名单 & 平台公共配置（客服微信号 / 收费说明，超管可在 App 内随时改）
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.beauty_platform_admins (
    user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    note TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.beauty_platform_admins ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Beauty platform admin self select" ON public.beauty_platform_admins;
CREATE POLICY "Beauty platform admin self select"
    ON public.beauty_platform_admins FOR SELECT
    TO authenticated
    USING (user_id = auth.uid());

-- 开源安全说明：
-- 此迁移脚本严禁硬编码任何个人邮箱、手机号或密码。
-- 部署完成后，请参考 supabase/bootstrap_admin.example.sql 在你自己的 Supabase SQL Editor 中
-- 手动将首个平台超级管理员账号写入 public.beauty_platform_admins。

CREATE TABLE IF NOT EXISTS public.beauty_platform_config (
    id SMALLINT PRIMARY KEY DEFAULT 1 CHECK (id = 1),
    support_wechat TEXT NOT NULL DEFAULT '请联系平台客服微信开通授权或找回密码',
    pricing_notice TEXT NOT NULL DEFAULT '美业通正式版支持月卡/年卡/永久授权，联系平台客服微信转账后秒级开通或获取激活码。',
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO public.beauty_platform_config (id) VALUES (1)
ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.beauty_platform_config ENABLE ROW LEVEL SECURITY;

-- ============================================================================
-- 2. 用户实名手机号目录表 & 门店商业授权字段 & 激活卡密表 & 找回密码工单表
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.beauty_user_directory (
    user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    phone TEXT,
    email TEXT NOT NULL DEFAULT '',
    real_name TEXT NOT NULL DEFAULT '',
    must_change_password BOOLEAN NOT NULL DEFAULT false,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_beauty_user_directory_phone
    ON public.beauty_user_directory (phone)
    WHERE phone IS NOT NULL AND trim(phone) <> '';

ALTER TABLE public.beauty_user_directory ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Beauty user directory self select" ON public.beauty_user_directory;
CREATE POLICY "Beauty user directory self select"
    ON public.beauty_user_directory FOR SELECT
    TO authenticated
    USING (user_id = auth.uid());

-- 扩展门店表：增加老板实名/手机号与收费授权状态（默认未开通，需后台开通或输入激活码）
ALTER TABLE public.beauty_shop_profiles
    ADD COLUMN IF NOT EXISTS owner_name TEXT NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS owner_phone TEXT NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS license_status TEXT NOT NULL DEFAULT 'pending_activation',
    ADD COLUMN IF NOT EXISTS license_plan TEXT NOT NULL DEFAULT 'unpaid',
    ADD COLUMN IF NOT EXISTS license_expires_at TIMESTAMPTZ;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'chk_beauty_shop_license_status'
    ) THEN
        ALTER TABLE public.beauty_shop_profiles
            ADD CONSTRAINT chk_beauty_shop_license_status
            CHECK (license_status IN ('pending_activation', 'active', 'suspended'));
    END IF;
END $$;

-- 现有超管测试店自动设为永久正式授权，无缝保留已有数据
UPDATE public.beauty_shop_profiles
SET license_status = 'active',
    license_plan = 'lifetime',
    license_expires_at = NULL,
    owner_name = CASE WHEN trim(owner_name) = '' THEN '平台管理员' ELSE owner_name END
WHERE owner_id IN (SELECT user_id FROM public.beauty_platform_admins);

-- 为已有老用户回填目录表
INSERT INTO public.beauty_user_directory (user_id, email, real_name)
SELECT u.id, coalesce(u.email, ''), coalesce(nullif(p.owner_name, ''), '老板')
FROM auth.users u
JOIN public.beauty_shop_profiles p ON p.owner_id = u.id
ON CONFLICT (user_id) DO NOTHING;

-- 员工表增加 phone 字段
ALTER TABLE public.beauty_shop_staff
    ADD COLUMN IF NOT EXISTS phone TEXT NOT NULL DEFAULT '';

-- 一次性激活卡密表（支持月卡/年卡/永久卡）
CREATE TABLE IF NOT EXISTS public.beauty_activation_codes (
    code TEXT PRIMARY KEY,
    plan_type TEXT NOT NULL CHECK (plan_type IN ('monthly', 'yearly', 'lifetime')),
    duration_days INT NOT NULL CHECK (duration_days >= 0),
    note TEXT NOT NULL DEFAULT '',
    created_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    used_by_shop_owner_id UUID REFERENCES public.beauty_shop_profiles(owner_id) ON DELETE SET NULL,
    used_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_beauty_activation_codes_created
    ON public.beauty_activation_codes (created_at DESC);

ALTER TABLE public.beauty_activation_codes ENABLE ROW LEVEL SECURITY;

-- 找回密码工单表（未登录用户也可提交，超管/老板核实后一键重置）
CREATE TABLE IF NOT EXISTS public.beauty_password_reset_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    phone TEXT NOT NULL CHECK (char_length(trim(phone)) >= 4),
    real_name TEXT NOT NULL CHECK (char_length(trim(real_name)) > 0),
    shop_name TEXT NOT NULL DEFAULT '',
    role_hint TEXT NOT NULL DEFAULT 'owner' CHECK (role_hint IN ('owner', 'staff')),
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'resolved', 'rejected')),
    resolved_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    resolved_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_beauty_pwd_reset_status_created
    ON public.beauty_password_reset_requests (status, created_at DESC);

ALTER TABLE public.beauty_password_reset_requests ENABLE ROW LEVEL SECURITY;

-- ============================================================================
-- 3. 辅助校验函数（平台超管判定、卡密生成、门店有效授权判定）
-- ============================================================================
CREATE OR REPLACE FUNCTION public.beauty_is_platform_admin(p_uid UUID DEFAULT auth.uid())
RETURNS BOOLEAN
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.beauty_platform_admins WHERE user_id = p_uid
    );
$$;

CREATE OR REPLACE FUNCTION public.beauty_generate_activation_code()
RETURNS TEXT
LANGUAGE plpgsql
AS $$
DECLARE
    v_chars CONSTANT TEXT := '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
    v_part1 TEXT;
    v_part2 TEXT;
    v_code TEXT;
    v_i INT;
BEGIN
    LOOP
        v_part1 := '';
        v_part2 := '';
        FOR v_i IN 1..4 LOOP
            v_part1 := v_part1 || substr(v_chars, 1 + floor(random() * length(v_chars))::INT, 1);
            v_part2 := v_part2 || substr(v_chars, 1 + floor(random() * length(v_chars))::INT, 1);
        END LOOP;
        v_code := 'MYT-' || v_part1 || '-' || v_part2;
        EXIT WHEN NOT EXISTS (
            SELECT 1 FROM public.beauty_activation_codes WHERE code = v_code
        );
    END LOOP;
    RETURN v_code;
END;
$$;

CREATE OR REPLACE FUNCTION public.beauty_assert_shop_licensed(p_shop_owner_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_shop public.beauty_shop_profiles%ROWTYPE;
BEGIN
    SELECT * INTO v_shop
    FROM public.beauty_shop_profiles
    WHERE owner_id = p_shop_owner_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION '未找到门店信息';
    END IF;

    IF v_shop.license_status = 'suspended' THEN
        RAISE EXCEPTION 'LICENSE_SUSPENDED: 该门店授权已被停用，请联系平台客服';
    END IF;

    IF v_shop.license_status <> 'active' THEN
        RAISE EXCEPTION 'LICENSE_UNACTIVATED: 门店尚未开通正式授权，请输入激活码或联系平台客服开通';
    END IF;

    IF v_shop.license_plan <> 'lifetime'
       AND (v_shop.license_expires_at IS NULL OR v_shop.license_expires_at < now()) THEN
        RAISE EXCEPTION 'LICENSE_EXPIRED: 门店授权已到期（历史账本仍可查看和导出），续费后恢复记账';
    END IF;
END;
$$;

-- ============================================================================
-- 4. 公共信息、用户实名同步、找回密码工单 & 激活码兑换 RPC
-- ============================================================================
CREATE OR REPLACE FUNCTION public.beauty_get_platform_public_info()
RETURNS JSONB
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT jsonb_build_object(
        'support_wechat', c.support_wechat,
        'pricing_notice', c.pricing_notice
    )
    FROM public.beauty_platform_config c
    WHERE c.id = 1;
$$;

GRANT EXECUTE ON FUNCTION public.beauty_get_platform_public_info() TO anon, authenticated;

-- 注册/开店时同步用户实名与手机号目录
CREATE OR REPLACE FUNCTION public.beauty_register_user_directory(
    p_real_name TEXT,
    p_phone TEXT DEFAULT ''
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_email TEXT := '';
    v_name TEXT := trim(coalesce(p_real_name, ''));
    v_phone TEXT := nullif(trim(coalesce(p_phone, '')), '');
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION '未授权操作：请先登录';
    END IF;

    SELECT coalesce(email, '') INTO v_email FROM auth.users WHERE id = v_uid;

    INSERT INTO public.beauty_user_directory (user_id, phone, email, real_name)
    VALUES (v_uid, v_phone, v_email, v_name)
    ON CONFLICT (user_id) DO UPDATE
    SET phone = coalesce(EXCLUDED.phone, public.beauty_user_directory.phone),
        email = EXCLUDED.email,
        real_name = CASE WHEN EXCLUDED.real_name <> '' THEN EXCLUDED.real_name
                         ELSE public.beauty_user_directory.real_name END,
        updated_at = now();
END;
$$;

-- 老板开店注册初始化（支持记录老板真实姓名与手机号，默认 license_status = pending_activation）
CREATE OR REPLACE FUNCTION public.beauty_create_owner_shop(
    p_shop_name TEXT,
    p_owner_name TEXT,
    p_owner_phone TEXT DEFAULT ''
)
RETURNS public.beauty_shop_profiles
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_shop_name TEXT := trim(coalesce(p_shop_name, ''));
    v_owner_name TEXT := trim(coalesce(p_owner_name, ''));
    v_owner_phone TEXT := trim(coalesce(p_owner_phone, ''));
    v_profile public.beauty_shop_profiles%ROWTYPE;
    v_is_admin BOOLEAN := public.beauty_is_platform_admin(v_uid);
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION '未授权操作：请先登录';
    END IF;

    IF v_shop_name = '' THEN
        v_shop_name := '我的美业门店';
    END IF;

    PERFORM public.beauty_register_user_directory(v_owner_name, v_owner_phone);

    INSERT INTO public.beauty_shop_profiles (
        owner_id, shop_name, owner_name, owner_phone,
        license_status, license_plan, license_expires_at
    )
    VALUES (
        v_uid, v_shop_name, v_owner_name, v_owner_phone,
        CASE WHEN v_is_admin THEN 'active' ELSE 'pending_activation' END,
        CASE WHEN v_is_admin THEN 'lifetime' ELSE 'unpaid' END,
        NULL
    )
    ON CONFLICT (owner_id) DO UPDATE
    SET owner_name = CASE WHEN EXCLUDED.owner_name <> '' THEN EXCLUDED.owner_name
                          ELSE public.beauty_shop_profiles.owner_name END,
        owner_phone = CASE WHEN EXCLUDED.owner_phone <> '' THEN EXCLUDED.owner_phone
                           ELSE public.beauty_shop_profiles.owner_phone END
    RETURNING * INTO v_profile;

    RETURN v_profile;
END;
$$;

-- 升级员工申请加入：同步保存员工手机号与真实姓名到目录表与员工表
CREATE OR REPLACE FUNCTION public.beauty_request_join_shop(
    p_join_code TEXT,
    p_display_name TEXT,
    p_phone TEXT DEFAULT ''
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
    v_phone TEXT := trim(coalesce(p_phone, ''));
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
        RAISE EXCEPTION '请输入员工真实姓名';
    END IF;

    IF EXISTS (SELECT 1 FROM public.beauty_shop_profiles WHERE owner_id = v_uid) THEN
        RAISE EXCEPTION '当前账号已是门店老板，请使用其他手机号作为员工加入';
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

    SELECT coalesce(u.email, '') INTO v_email FROM auth.users u WHERE u.id = v_uid;
    PERFORM public.beauty_register_user_directory(v_name, v_phone);

    SELECT * INTO v_existing
    FROM public.beauty_shop_staff
    WHERE shop_owner_id = v_shop.owner_id
      AND user_id = v_uid;

    IF FOUND THEN
        IF v_existing.status = 'removed' THEN
            RAISE EXCEPTION '您已被「%」移除，无法使用邀请码重新加入，请联系老板处理', v_shop.shop_name;
        ELSIF v_existing.status = 'pending' THEN
            UPDATE public.beauty_shop_staff
            SET display_name = v_name, email = v_email, phone = v_phone
            WHERE id = v_existing.id;
            RETURN jsonb_build_object(
                'status', 'staff_pending',
                'shop_name', v_shop.shop_name,
                'display_name', v_name
            );
        END IF;
    END IF;

    INSERT INTO public.beauty_shop_staff (
        shop_owner_id, user_id, email, phone, display_name, status
    )
    VALUES (
        v_shop.owner_id, v_uid, v_email, v_phone, v_name, 'pending'
    );

    RETURN jsonb_build_object(
        'status', 'staff_pending',
        'shop_name', v_shop.shop_name,
        'display_name', v_name
    );
END;
$$;

-- 升级工作区状态返回：含 is_platform_admin、must_change_password、收费授权状态与客服信息
CREATE OR REPLACE FUNCTION public.beauty_get_workspace_status()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_is_admin BOOLEAN := public.beauty_is_platform_admin(v_uid);
    v_must_change BOOLEAN := false;
    v_shop public.beauty_shop_profiles%ROWTYPE;
    v_staff public.beauty_shop_staff%ROWTYPE;
    v_cfg public.beauty_platform_config%ROWTYPE;
    v_pending_count INT := 0;
    v_pending_resets INT := 0;
    v_effective_license TEXT;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION '未授权访问：请先登录账号';
    END IF;

    SELECT coalesce(d.must_change_password, false) INTO v_must_change
    FROM public.beauty_user_directory d WHERE d.user_id = v_uid;

    SELECT * INTO v_cfg FROM public.beauty_platform_config WHERE id = 1;

    IF v_is_admin THEN
        SELECT count(*)::INT INTO v_pending_resets
        FROM public.beauty_password_reset_requests WHERE status = 'pending';
    END IF;

    -- 1. 老板
    SELECT * INTO v_shop
    FROM public.beauty_shop_profiles
    WHERE owner_id = v_uid;

    IF FOUND THEN
        SELECT count(*)::INT INTO v_pending_count
        FROM public.beauty_shop_staff
        WHERE shop_owner_id = v_uid AND status = 'pending';

        v_effective_license := CASE
            WHEN v_shop.license_status = 'suspended' THEN 'suspended'
            WHEN v_shop.license_status <> 'active' THEN 'pending_activation'
            WHEN v_shop.license_plan = 'lifetime' THEN 'active'
            WHEN v_shop.license_expires_at IS NULL OR v_shop.license_expires_at < now() THEN 'expired'
            ELSE 'active'
        END;

        RETURN jsonb_build_object(
            'status', 'owner',
            'role', 'owner',
            'shop_owner_id', v_shop.owner_id,
            'shop_name', v_shop.shop_name,
            'display_name', coalesce(nullif(v_shop.owner_name, ''), '老板'),
            'join_code', v_shop.join_code,
            'staff_max_amount_cents', v_shop.staff_max_amount_cents,
            'pending_staff_count', v_pending_count,
            'is_platform_admin', v_is_admin,
            'must_change_password', coalesce(v_must_change, false),
            'license_status', v_effective_license,
            'license_plan', v_shop.license_plan,
            'license_expires_at', v_shop.license_expires_at,
            'support_wechat', coalesce(v_cfg.support_wechat, ''),
            'pricing_notice', coalesce(v_cfg.pricing_notice, ''),
            'pending_reset_count', v_pending_resets
        );
    END IF;

    -- 2. 在职员工
    SELECT * INTO v_staff
    FROM public.beauty_shop_staff
    WHERE user_id = v_uid AND status = 'active'
    ORDER BY approved_at DESC NULLS LAST
    LIMIT 1;

    IF FOUND THEN
        SELECT * INTO v_shop
        FROM public.beauty_shop_profiles
        WHERE owner_id = v_staff.shop_owner_id;

        v_effective_license := CASE
            WHEN v_shop.license_status = 'suspended' THEN 'suspended'
            WHEN v_shop.license_status <> 'active' THEN 'pending_activation'
            WHEN v_shop.license_plan = 'lifetime' THEN 'active'
            WHEN v_shop.license_expires_at IS NULL OR v_shop.license_expires_at < now() THEN 'expired'
            ELSE 'active'
        END;

        RETURN jsonb_build_object(
            'status', 'staff_active',
            'role', 'staff',
            'shop_owner_id', v_shop.owner_id,
            'shop_name', v_shop.shop_name,
            'display_name', v_staff.display_name,
            'join_code', '',
            'staff_max_amount_cents', v_shop.staff_max_amount_cents,
            'pending_staff_count', 0,
            'is_platform_admin', v_is_admin,
            'must_change_password', coalesce(v_must_change, false),
            'license_status', v_effective_license,
            'license_plan', v_shop.license_plan,
            'license_expires_at', v_shop.license_expires_at,
            'support_wechat', coalesce(v_cfg.support_wechat, ''),
            'pricing_notice', coalesce(v_cfg.pricing_notice, ''),
            'pending_reset_count', v_pending_resets
        );
    END IF;

    -- 3. 待审核员工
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
            'pending_staff_count', 0,
            'is_platform_admin', v_is_admin,
            'must_change_password', coalesce(v_must_change, false),
            'license_status', 'active',
            'license_plan', v_shop.license_plan,
            'license_expires_at', v_shop.license_expires_at,
            'support_wechat', coalesce(v_cfg.support_wechat, ''),
            'pricing_notice', coalesce(v_cfg.pricing_notice, ''),
            'pending_reset_count', v_pending_resets
        );
    END IF;

    -- 4. 已移除员工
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
            'pending_staff_count', 0,
            'is_platform_admin', v_is_admin,
            'must_change_password', false,
            'license_status', 'suspended',
            'license_plan', 'unpaid',
            'license_expires_at', NULL,
            'support_wechat', coalesce(v_cfg.support_wechat, ''),
            'pricing_notice', coalesce(v_cfg.pricing_notice, ''),
            'pending_reset_count', v_pending_resets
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
        'pending_staff_count', 0,
        'is_platform_admin', v_is_admin,
        'must_change_password', coalesce(v_must_change, false),
        'license_status', 'pending_activation',
        'license_plan', 'unpaid',
        'license_expires_at', NULL,
        'support_wechat', coalesce(v_cfg.support_wechat, ''),
        'pricing_notice', coalesce(v_cfg.pricing_notice, ''),
        'pending_reset_count', v_pending_resets
    );
END;
$$;

-- 老板兑换一次性激活卡密（自动开通或顺延到期时间）
CREATE OR REPLACE FUNCTION public.beauty_redeem_activation_code(p_code TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_code TEXT := upper(trim(coalesce(p_code, '')));
    v_card public.beauty_activation_codes%ROWTYPE;
    v_shop public.beauty_shop_profiles%ROWTYPE;
    v_base_time TIMESTAMPTZ;
    v_new_expiry TIMESTAMPTZ;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION '未授权操作：请先登录';
    END IF;

    SELECT * INTO v_shop
    FROM public.beauty_shop_profiles
    WHERE owner_id = v_uid
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION '仅门店老板可兑换激活码';
    END IF;

    SELECT * INTO v_card
    FROM public.beauty_activation_codes
    WHERE code = v_code
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION '激活码无效，请核对后重试';
    END IF;

    IF v_card.used_at IS NOT NULL THEN
        RAISE EXCEPTION '该激活码已被使用，无法重复兑换';
    END IF;

    IF v_card.plan_type = 'lifetime' THEN
        v_new_expiry := NULL;
    ELSE
        v_base_time := greatest(coalesce(v_shop.license_expires_at, now()), now());
        v_new_expiry := v_base_time + make_interval(days => v_card.duration_days);
    END IF;

    UPDATE public.beauty_activation_codes
    SET used_by_shop_owner_id = v_uid,
        used_at = now()
    WHERE code = v_code;

    UPDATE public.beauty_shop_profiles
    SET license_status = 'active',
        license_plan = CASE
            WHEN license_plan = 'lifetime' THEN 'lifetime'
            ELSE v_card.plan_type
        END,
        license_expires_at = CASE
            WHEN license_plan = 'lifetime' OR v_card.plan_type = 'lifetime' THEN NULL
            ELSE v_new_expiry
        END
    WHERE owner_id = v_uid
    RETURNING * INTO v_shop;

    RETURN jsonb_build_object(
        'license_status', v_shop.license_status,
        'license_plan', v_shop.license_plan,
        'license_expires_at', v_shop.license_expires_at
    );
END;
$$;

-- 忘记密码工单提交（未登录也可提交，5 分钟内同手机号去重防刷）
CREATE OR REPLACE FUNCTION public.beauty_submit_password_reset_request(
    p_phone TEXT,
    p_real_name TEXT,
    p_shop_name TEXT DEFAULT '',
    p_role_hint TEXT DEFAULT 'owner'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_phone TEXT := trim(coalesce(p_phone, ''));
    v_name TEXT := trim(coalesce(p_real_name, ''));
    v_shop TEXT := trim(coalesce(p_shop_name, ''));
    v_role TEXT := CASE WHEN p_role_hint = 'staff' THEN 'staff' ELSE 'owner' END;
    v_id UUID;
BEGIN
    IF char_length(v_phone) < 4 THEN
        RAISE EXCEPTION '请输入正确的登录手机号';
    END IF;
    IF v_name = '' THEN
        RAISE EXCEPTION '请输入真实姓名以便核验身份';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.beauty_password_reset_requests
        WHERE phone = v_phone
          AND status = 'pending'
          AND created_at > now() - interval '5 minutes'
    ) THEN
        RETURN jsonb_build_object('submitted', true, 'duplicated', true);
    END IF;

    INSERT INTO public.beauty_password_reset_requests (phone, real_name, shop_name, role_hint)
    VALUES (v_phone, v_name, v_shop, v_role)
    RETURNING id INTO v_id;

    RETURN jsonb_build_object('submitted', true, 'duplicated', false, 'request_id', v_id);
END;
$$;

GRANT EXECUTE ON FUNCTION public.beauty_submit_password_reset_request(TEXT, TEXT, TEXT, TEXT) TO anon, authenticated;

-- 用户修改完密码后清除强制改密标记
CREATE OR REPLACE FUNCTION public.beauty_clear_must_change_password()
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION '未授权操作：请先登录';
    END IF;
    UPDATE public.beauty_user_directory
    SET must_change_password = false,
        updated_at = now()
    WHERE user_id = auth.uid();
END;
$$;

-- ============================================================================
-- 5. 分层后台重置密码 RPC（老板重置本店员工 / 平台超管重置任意老板与员工）
-- ============================================================================

-- 内部受控密码更新（更新 auth.users bcrypt 密文并打上强制改密标记）
CREATE OR REPLACE FUNCTION public.beauty_internal_set_password(
    p_target_user_id UUID,
    p_temp_password TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
    IF char_length(coalesce(p_temp_password, '')) < 6 THEN
        RAISE EXCEPTION '临时密码长度至少 6 位';
    END IF;

    UPDATE auth.users
    SET encrypted_password = extensions.crypt(p_temp_password, extensions.gen_salt('bf', 10)),
        updated_at = now()
    WHERE id = p_target_user_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION '目标账号不存在';
    END IF;

    INSERT INTO public.beauty_user_directory (user_id, email, must_change_password)
    SELECT id, coalesce(email, ''), true
    FROM auth.users WHERE id = p_target_user_id
    ON CONFLICT (user_id) DO UPDATE
    SET must_change_password = true,
        updated_at = now();
END;
$$;

REVOKE ALL ON FUNCTION public.beauty_internal_set_password(UUID, TEXT) FROM PUBLIC, anon, authenticated;

-- 老板一键重置本店员工密码
CREATE OR REPLACE FUNCTION public.beauty_owner_reset_staff_password(
    p_staff_id UUID,
    p_temp_password TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_staff public.beauty_shop_staff%ROWTYPE;
BEGIN
    IF v_uid IS NULL OR NOT EXISTS (
        SELECT 1 FROM public.beauty_shop_profiles WHERE owner_id = v_uid
    ) THEN
        RAISE EXCEPTION '权限不足：仅门店老板可重置员工密码';
    END IF;

    SELECT * INTO v_staff
    FROM public.beauty_shop_staff
    WHERE id = p_staff_id
      AND shop_owner_id = v_uid
      AND status IN ('active', 'pending');

    IF NOT FOUND THEN
        RAISE EXCEPTION '未找到本店该员工记录';
    END IF;

    PERFORM public.beauty_internal_set_password(v_staff.user_id, p_temp_password);

    RETURN jsonb_build_object(
        'ok', true,
        'display_name', v_staff.display_name,
        'phone', v_staff.phone
    );
END;
$$;

-- 平台超管一键重置任意老板或员工密码（并可选关闭对应找回密码工单）
CREATE OR REPLACE FUNCTION public.beauty_admin_reset_user_password(
    p_target_user_id UUID,
    p_temp_password TEXT,
    p_request_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
BEGIN
    IF NOT public.beauty_is_platform_admin(v_uid) THEN
        RAISE EXCEPTION '权限不足：仅平台超级管理员可执行此操作';
    END IF;

    PERFORM public.beauty_internal_set_password(p_target_user_id, p_temp_password);

    IF p_request_id IS NOT NULL THEN
        UPDATE public.beauty_password_reset_requests
        SET status = 'resolved',
            resolved_by = v_uid,
            resolved_at = now()
        WHERE id = p_request_id;
    END IF;

    RETURN jsonb_build_object('ok', true, 'user_id', p_target_user_id);
END;
$$;

-- ============================================================================
-- 6. 升级写业务 RPC：强制校验门店有效收费授权（未开通/到期禁止记账，保留只读查账导出）
-- ============================================================================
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

    PERFORM public.beauty_assert_shop_licensed(v_ctx.shop_owner_id);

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

    PERFORM public.beauty_assert_shop_licensed(v_ctx.shop_owner_id);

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

    IF v_ctx.role <> 'owner'
       AND v_ctx.staff_max_amount_cents > 0
       AND p_amount_cents > v_ctx.staff_max_amount_cents THEN
        RAISE EXCEPTION '单笔金额超出员工操作限额（上限 ¥%），请联系老板亲自操作',
            to_char(v_ctx.staff_max_amount_cents / 100.0, 'FM999999990.00');
    END IF;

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

-- 升级员工列表返回：补充 phone 字段
DROP FUNCTION IF EXISTS public.beauty_list_staff();
CREATE OR REPLACE FUNCTION public.beauty_list_staff()
RETURNS TABLE (
    id UUID,
    user_id UUID,
    email TEXT,
    phone TEXT,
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
    SELECT s.id, s.user_id, s.email, s.phone, s.display_name, s.status,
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

-- ============================================================================
-- 7. 平台超级管理员后台专用 RPC（全部强校验 beauty_is_platform_admin）
-- ============================================================================

CREATE OR REPLACE FUNCTION public.beauty_admin_list_shops(p_query TEXT DEFAULT '')
RETURNS TABLE (
    owner_id UUID,
    shop_name TEXT,
    owner_name TEXT,
    owner_phone TEXT,
    owner_email TEXT,
    license_status TEXT,
    license_plan TEXT,
    license_expires_at TIMESTAMPTZ,
    staff_count BIGINT,
    member_count BIGINT,
    created_at TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_q TEXT := trim(coalesce(p_query, ''));
BEGIN
    IF NOT public.beauty_is_platform_admin(auth.uid()) THEN
        RAISE EXCEPTION '权限不足：仅平台超级管理员可访问';
    END IF;

    RETURN QUERY
    SELECT
        p.owner_id,
        p.shop_name,
        p.owner_name,
        coalesce(nullif(p.owner_phone, ''), d.phone, '') AS owner_phone,
        coalesce(u.email::TEXT, '') AS owner_email,
        CASE
            WHEN p.license_status = 'suspended' THEN 'suspended'
            WHEN p.license_status <> 'active' THEN 'pending_activation'
            WHEN p.license_plan = 'lifetime' THEN 'active'
            WHEN p.license_expires_at IS NULL OR p.license_expires_at < now() THEN 'expired'
            ELSE 'active'
        END AS license_status,
        p.license_plan,
        p.license_expires_at,
        (SELECT count(*) FROM public.beauty_shop_staff s WHERE s.shop_owner_id = p.owner_id AND s.status = 'active') AS staff_count,
        (SELECT count(*) FROM public.beauty_members m WHERE m.owner_id = p.owner_id) AS member_count,
        p.created_at
    FROM public.beauty_shop_profiles p
    LEFT JOIN auth.users u ON u.id = p.owner_id
    LEFT JOIN public.beauty_user_directory d ON d.user_id = p.owner_id
    WHERE v_q = ''
       OR p.shop_name ILIKE '%' || v_q || '%'
       OR p.owner_name ILIKE '%' || v_q || '%'
       OR p.owner_phone ILIKE '%' || v_q || '%'
       OR coalesce(d.phone, '') ILIKE '%' || v_q || '%'
       OR coalesce(u.email, '') ILIKE '%' || v_q || '%'
    ORDER BY
        CASE WHEN p.license_status = 'pending_activation' THEN 0 ELSE 1 END,
        p.created_at DESC
    LIMIT 100;
END;
$$;

-- 平台超管一键开通 / 续期 / 永久授权 / 停用门店
CREATE OR REPLACE FUNCTION public.beauty_admin_grant_license(
    p_shop_owner_id UUID,
    p_action TEXT,      -- 'monthly' / 'yearly' / 'lifetime' / 'suspend' / 'pending'
    p_days INT DEFAULT 31
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_shop public.beauty_shop_profiles%ROWTYPE;
    v_base TIMESTAMPTZ;
    v_new_expiry TIMESTAMPTZ;
BEGIN
    IF NOT public.beauty_is_platform_admin(auth.uid()) THEN
        RAISE EXCEPTION '权限不足：仅平台超级管理员可操作授权';
    END IF;

    SELECT * INTO v_shop
    FROM public.beauty_shop_profiles
    WHERE owner_id = p_shop_owner_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION '未找到目标门店';
    END IF;

    IF p_action = 'suspend' THEN
        UPDATE public.beauty_shop_profiles
        SET license_status = 'suspended'
        WHERE owner_id = p_shop_owner_id
        RETURNING * INTO v_shop;
    ELSIF p_action = 'pending' THEN
        UPDATE public.beauty_shop_profiles
        SET license_status = 'pending_activation',
            license_plan = 'unpaid',
            license_expires_at = NULL
        WHERE owner_id = p_shop_owner_id
        RETURNING * INTO v_shop;
    ELSIF p_action = 'lifetime' THEN
        UPDATE public.beauty_shop_profiles
        SET license_status = 'active',
            license_plan = 'lifetime',
            license_expires_at = NULL
        WHERE owner_id = p_shop_owner_id
        RETURNING * INTO v_shop;
    ELSIF p_action IN ('monthly', 'yearly', 'days') THEN
        v_base := greatest(coalesce(v_shop.license_expires_at, now()), now());
        v_new_expiry := v_base + make_interval(days => greatest(1, coalesce(p_days, 31)));
        UPDATE public.beauty_shop_profiles
        SET license_status = 'active',
            license_plan = CASE WHEN p_action = 'days' THEN 'custom' ELSE p_action END,
            license_expires_at = v_new_expiry
        WHERE owner_id = p_shop_owner_id
        RETURNING * INTO v_shop;
    ELSE
        RAISE EXCEPTION '无效的授权操作类型: %', p_action;
    END IF;

    RETURN jsonb_build_object(
        'owner_id', v_shop.owner_id,
        'license_status', v_shop.license_status,
        'license_plan', v_shop.license_plan,
        'license_expires_at', v_shop.license_expires_at
    );
END;
$$;

-- 平台超管生成一次性激活卡密
CREATE OR REPLACE FUNCTION public.beauty_admin_generate_codes(
    p_plan_type TEXT,    -- 'monthly' / 'yearly' / 'lifetime'
    p_count INT DEFAULT 1,
    p_note TEXT DEFAULT ''
)
RETURNS TABLE (
    code TEXT,
    plan_type TEXT,
    duration_days INT,
    note TEXT,
    created_at TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_days INT;
    v_i INT;
    v_cnt INT := greatest(1, least(coalesce(p_count, 1), 20));
    v_code TEXT;
BEGIN
    IF NOT public.beauty_is_platform_admin(v_uid) THEN
        RAISE EXCEPTION '权限不足：仅平台超级管理员可生成激活码';
    END IF;

    v_days := CASE p_plan_type
        WHEN 'monthly' THEN 31
        WHEN 'yearly' THEN 366
        WHEN 'lifetime' THEN 0
        ELSE NULL
    END;

    IF v_days IS NULL THEN
        RAISE EXCEPTION '无效的套餐类型（仅支持 monthly / yearly / lifetime）';
    END IF;

    FOR v_i IN 1..v_cnt LOOP
        v_code := public.beauty_generate_activation_code();
        INSERT INTO public.beauty_activation_codes (code, plan_type, duration_days, note, created_by)
        VALUES (v_code, p_plan_type, v_days, trim(coalesce(p_note, '')), v_uid);
        RETURN QUERY
        SELECT c.code, c.plan_type, c.duration_days, c.note, c.created_at
        FROM public.beauty_activation_codes c WHERE c.code = v_code;
    END LOOP;
END;
$$;

-- 平台超管查看卡密列表
CREATE OR REPLACE FUNCTION public.beauty_admin_list_codes(p_limit INT DEFAULT 50)
RETURNS TABLE (
    code TEXT,
    plan_type TEXT,
    duration_days INT,
    note TEXT,
    used_shop_name TEXT,
    used_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF NOT public.beauty_is_platform_admin(auth.uid()) THEN
        RAISE EXCEPTION '权限不足：仅平台超级管理员可查看激活码';
    END IF;

    RETURN QUERY
    SELECT
        c.code,
        c.plan_type,
        c.duration_days,
        c.note,
        coalesce(p.shop_name, '') AS used_shop_name,
        c.used_at,
        c.created_at
    FROM public.beauty_activation_codes c
    LEFT JOIN public.beauty_shop_profiles p ON p.owner_id = c.used_by_shop_owner_id
    ORDER BY (c.used_at IS NOT NULL), c.created_at DESC
    LIMIT greatest(1, least(coalesce(p_limit, 50), 200));
END;
$$;

-- 平台超管搜索任意老板或员工（用于一键重置密码）
CREATE OR REPLACE FUNCTION public.beauty_admin_search_users(p_query TEXT DEFAULT '')
RETURNS TABLE (
    user_id UUID,
    real_name TEXT,
    phone TEXT,
    email TEXT,
    role TEXT,
    shop_name TEXT,
    must_change_password BOOLEAN,
    created_at TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_q TEXT := trim(coalesce(p_query, ''));
BEGIN
    IF NOT public.beauty_is_platform_admin(auth.uid()) THEN
        RAISE EXCEPTION '权限不足：仅平台超级管理员可搜索全部账号';
    END IF;

    RETURN QUERY
    SELECT
        u.id AS user_id,
        coalesce(nullif(d.real_name, ''), nullif(p.owner_name, ''), nullif(s.display_name, ''), '未命名') AS real_name,
        coalesce(nullif(d.phone, ''), nullif(p.owner_phone, ''), nullif(s.phone, ''), '') AS phone,
        coalesce(u.email::TEXT, '') AS email,
        CASE
            WHEN p.owner_id IS NOT NULL THEN 'owner'
            WHEN s.id IS NOT NULL THEN 'staff'
            ELSE 'user'
        END AS role,
        coalesce(p.shop_name, sp.shop_name, '') AS shop_name,
        coalesce(d.must_change_password, false) AS must_change_password,
        u.created_at
    FROM auth.users u
    LEFT JOIN public.beauty_user_directory d ON d.user_id = u.id
    LEFT JOIN public.beauty_shop_profiles p ON p.owner_id = u.id
    LEFT JOIN LATERAL (
        SELECT st.* FROM public.beauty_shop_staff st
        WHERE st.user_id = u.id
        ORDER BY st.created_at DESC
        LIMIT 1
    ) s ON true
    LEFT JOIN public.beauty_shop_profiles sp ON sp.owner_id = s.shop_owner_id
    WHERE (p.owner_id IS NOT NULL OR s.id IS NOT NULL OR d.user_id IS NOT NULL)
      AND (
          v_q = ''
          OR coalesce(d.real_name, '') ILIKE '%' || v_q || '%'
          OR coalesce(p.owner_name, '') ILIKE '%' || v_q || '%'
          OR coalesce(s.display_name, '') ILIKE '%' || v_q || '%'
          OR coalesce(d.phone, '') ILIKE '%' || v_q || '%'
          OR coalesce(p.owner_phone, '') ILIKE '%' || v_q || '%'
          OR coalesce(s.phone, '') ILIKE '%' || v_q || '%'
          OR coalesce(p.shop_name, '') ILIKE '%' || v_q || '%'
          OR coalesce(u.email, '') ILIKE '%' || v_q || '%'
      )
    ORDER BY u.created_at DESC
    LIMIT 60;
END;
$$;

-- 平台超管查看找回密码工单列表
CREATE OR REPLACE FUNCTION public.beauty_admin_list_reset_requests()
RETURNS TABLE (
    id UUID,
    phone TEXT,
    real_name TEXT,
    shop_name TEXT,
    role_hint TEXT,
    status TEXT,
    matched_user_id UUID,
    matched_real_name TEXT,
    matched_shop_name TEXT,
    created_at TIMESTAMPTZ,
    resolved_at TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF NOT public.beauty_is_platform_admin(auth.uid()) THEN
        RAISE EXCEPTION '权限不足：仅平台超级管理员可查看工单';
    END IF;

    RETURN QUERY
    SELECT
        r.id,
        r.phone,
        r.real_name,
        r.shop_name,
        r.role_hint,
        r.status,
        d.user_id AS matched_user_id,
        coalesce(d.real_name, '') AS matched_real_name,
        coalesce(p.shop_name, sp.shop_name, '') AS matched_shop_name,
        r.created_at,
        r.resolved_at
    FROM public.beauty_password_reset_requests r
    LEFT JOIN public.beauty_user_directory d ON d.phone = r.phone
    LEFT JOIN public.beauty_shop_profiles p ON p.owner_id = d.user_id
    LEFT JOIN LATERAL (
        SELECT st.shop_owner_id FROM public.beauty_shop_staff st
        WHERE st.user_id = d.user_id
        ORDER BY st.created_at DESC LIMIT 1
    ) st ON true
    LEFT JOIN public.beauty_shop_profiles sp ON sp.owner_id = st.shop_owner_id
    ORDER BY
        CASE r.status WHEN 'pending' THEN 0 ELSE 1 END,
        r.created_at DESC
    LIMIT 50;
END;
$$;

-- 平台超管驳回/关闭找回密码工单
CREATE OR REPLACE FUNCTION public.beauty_admin_reject_reset_request(p_request_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF NOT public.beauty_is_platform_admin(auth.uid()) THEN
        RAISE EXCEPTION '权限不足：仅平台超级管理员可操作工单';
    END IF;

    UPDATE public.beauty_password_reset_requests
    SET status = 'rejected',
        resolved_by = auth.uid(),
        resolved_at = now()
    WHERE id = p_request_id;
END;
$$;

-- 平台超管在线修改客服微信与收费提示文案
CREATE OR REPLACE FUNCTION public.beauty_admin_update_platform_config(
    p_support_wechat TEXT,
    p_pricing_notice TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_cfg public.beauty_platform_config%ROWTYPE;
BEGIN
    IF NOT public.beauty_is_platform_admin(auth.uid()) THEN
        RAISE EXCEPTION '权限不足：仅平台超级管理员可修改平台配置';
    END IF;

    UPDATE public.beauty_platform_config
    SET support_wechat = trim(coalesce(p_support_wechat, '')),
        pricing_notice = trim(coalesce(p_pricing_notice, '')),
        updated_at = now()
    WHERE id = 1
    RETURNING * INTO v_cfg;

    RETURN jsonb_build_object(
        'support_wechat', v_cfg.support_wechat,
        'pricing_notice', v_cfg.pricing_notice
    );
END;
$$;
