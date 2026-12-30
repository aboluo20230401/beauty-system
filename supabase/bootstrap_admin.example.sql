-- ============================================================================
-- bootstrap_admin.example.sql
-- 开源自部署指南：授予首个「平台超级管理员」权限（切勿将填写真实账号后的文件提交到 Git！）
--
-- 使用方法：
--   1. 先在「美业通」App 内注册你的管理员账号（11 位手机号或邮箱均可）；
--   2. 复制本文件为 supabase/bootstrap_admin.local.sql（已被 .gitignore 忽略）或直接在
--      Supabase Dashboard -> SQL Editor 中粘贴运行；
--   3. 将下方 <YOUR_ADMIN_ACCOUNT> 替换为你的真实账号：
--      - 若用 11 位手机号注册（例如 13800138000），填写：13800138000@phone.meiyetong.local
--      - 若用邮箱注册，直接填写你的邮箱地址。
-- ============================================================================

INSERT INTO public.beauty_platform_admins (user_id, note)
SELECT id, '平台超级管理员'
FROM auth.users
WHERE lower(email) = lower('<YOUR_ADMIN_ACCOUNT>')
ON CONFLICT (user_id) DO NOTHING;

-- 将平台超管本人的测试门店自动设为永久正式授权
UPDATE public.beauty_shop_profiles
SET license_status = 'active',
    license_plan = 'lifetime',
    license_expires_at = NULL
WHERE owner_id IN (SELECT user_id FROM public.beauty_platform_admins);
