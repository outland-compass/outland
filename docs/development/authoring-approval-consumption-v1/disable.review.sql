-- REVIEW ONLY. Preserve all receipts, even when disabling the RPC.
REVOKE EXECUTE ON FUNCTION public.sideworld_private_authoring_approved_save_v1(jsonb,jsonb) FROM PUBLIC, anon, authenticated, service_role;
