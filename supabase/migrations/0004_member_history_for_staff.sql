-- ============================================================================
-- 0004_member_history_for_staff.sql
-- 美业通 v2.1 — 收银查卡点击顾客查看其全部消费与充值记录（按时间倒序，老板与员工均可用）
-- 说明：
--   - 当传入 p_member_id（查看某位顾客的明细）时，在职员工也可查看该顾客在本店的全部记录
--     （仍强制脱敏手机号，不暴露完整 11 位手机号）。
--   - 当 p_member_id 为空（员工「我的流水」页）时，员工仍仅看本人经手流水，防全店拖库。
-- ============================================================================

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
      AND (v_ctx.role = 'owner' OR p_member_id IS NOT NULL OR e.operator_id = v_uid)
      AND (p_start IS NULL OR e.created_at >= p_start)
      AND (p_end IS NULL OR e.created_at < p_end)
      AND (p_member_id IS NULL OR e.member_id = p_member_id)
    ORDER BY e.created_at DESC
    LIMIT greatest(1, least(coalesce(p_limit, 200), 1000));
END;
$$;
