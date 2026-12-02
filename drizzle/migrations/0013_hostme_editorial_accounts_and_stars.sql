CREATE OR REPLACE FUNCTION public.make_slug(p_name text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = public
AS $$
  SELECT coalesce(
    nullif(trim(both '-' from left(regexp_replace(lower(coalesce(p_name, '')), '[^a-z0-9]+', '-', 'g'), 60)), ''),
    'page'
  )
$$;

CREATE TABLE public.host_slug_aliases (
  alias_slug text PRIMARY KEY,
  host_id uuid NOT NULL REFERENCES public.hosts(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT ON public.host_slug_aliases TO anon, authenticated;
GRANT ALL ON public.host_slug_aliases TO service_role;
ALTER TABLE public.host_slug_aliases ENABLE ROW LEVEL SECURITY;
CREATE POLICY host_slug_aliases_public_read ON public.host_slug_aliases FOR SELECT TO anon, authenticated USING (true);

CREATE TABLE public.static_page_slug_aliases (
  alias_slug text PRIMARY KEY,
  page_key text NOT NULL REFERENCES public.static_pages(key) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT ON public.static_page_slug_aliases TO anon, authenticated;
GRANT ALL ON public.static_page_slug_aliases TO service_role;
ALTER TABLE public.static_page_slug_aliases ENABLE ROW LEVEL SECURITY;
CREATE POLICY static_page_slug_aliases_public_read ON public.static_page_slug_aliases FOR SELECT TO anon, authenticated USING (true);

ALTER TABLE public.hosts ADD COLUMN IF NOT EXISTS lifetime_stars bigint NOT NULL DEFAULT 0;
ALTER TABLE public.board_posts ADD COLUMN IF NOT EXISTS stars integer NOT NULL DEFAULT 0;
ALTER TABLE public.static_pages ADD COLUMN IF NOT EXISTS group_name text NOT NULL DEFAULT 'Resources';
ALTER TABLE public.static_pages ADD COLUMN IF NOT EXISTS visit_url text;

CREATE TABLE public.platform_settings (
  id integer PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  base_fee_percent numeric NOT NULL DEFAULT 6.30 CHECK (base_fee_percent >= 0),
  fee_tax_percent numeric NOT NULL DEFAULT 18.00 CHECK (fee_tax_percent >= 0),
  fixed_fee_amount numeric NOT NULL DEFAULT 0.00 CHECK (fixed_fee_amount >= 0),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (((base_fee_percent / 100) * (1 + fee_tax_percent / 100)) < 1)
);
GRANT SELECT, UPDATE ON public.platform_settings TO authenticated;
GRANT ALL ON public.platform_settings TO service_role;
ALTER TABLE public.platform_settings ENABLE ROW LEVEL SECURITY;
CREATE POLICY platform_settings_authenticated_read ON public.platform_settings FOR SELECT TO authenticated USING (true);
CREATE POLICY platform_settings_owner_update ON public.platform_settings FOR UPDATE TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());
INSERT INTO public.platform_settings (id, base_fee_percent, fee_tax_percent, fixed_fee_amount)
VALUES (1, 6.30, 18.00, 0.00)
ON CONFLICT (id) DO NOTHING;

CREATE OR REPLACE FUNCTION public.platform_settings_touch_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END
$$;
CREATE TRIGGER platform_settings_touch_updated_at
BEFORE UPDATE ON public.platform_settings
FOR EACH ROW EXECUTE FUNCTION public.platform_settings_touch_updated_at();

CREATE TABLE public.stripe_dynamic_prices (
  kind text NOT NULL,
  amount_cents integer NOT NULL CHECK (amount_cents > 0),
  price_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (kind, amount_cents),
  UNIQUE (price_id)
);
GRANT ALL ON public.stripe_dynamic_prices TO service_role;
ALTER TABLE public.stripe_dynamic_prices ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.board_post_stars (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id uuid NOT NULL REFERENCES public.board_posts(id) ON DELETE CASCADE,
  user_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (post_id, user_id)
);
GRANT SELECT, INSERT, DELETE ON public.board_post_stars TO authenticated;
GRANT ALL ON public.board_post_stars TO service_role;
ALTER TABLE public.board_post_stars ENABLE ROW LEVEL SECURITY;
CREATE POLICY board_post_stars_read_own ON public.board_post_stars FOR SELECT TO authenticated USING (user_id = auth.uid());
CREATE POLICY board_post_stars_insert_own ON public.board_post_stars FOR INSERT TO authenticated WITH CHECK (user_id = auth.uid());
CREATE POLICY board_post_stars_delete_own ON public.board_post_stars FOR DELETE TO authenticated USING (user_id = auth.uid());

CREATE OR REPLACE FUNCTION public.track_board_post_star()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_host uuid;
BEGIN
  IF TG_OP = 'INSERT' THEN
    UPDATE public.board_posts SET stars = stars + 1 WHERE id = NEW.post_id RETURNING host_id INTO v_host;
    IF v_host IS NOT NULL THEN
      UPDATE public.hosts SET lifetime_stars = lifetime_stars + 1 WHERE id = v_host;
    END IF;
    RETURN NEW;
  END IF;
  UPDATE public.board_posts SET stars = greatest(0, stars - 1) WHERE id = OLD.post_id;
  RETURN OLD;
END
$$;
CREATE TRIGGER board_post_stars_track
AFTER INSERT OR DELETE ON public.board_post_stars
FOR EACH ROW EXECUTE FUNCTION public.track_board_post_star();

CREATE TABLE public.host_transfer_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  host_id uuid NOT NULL,
  from_user_id uuid NOT NULL,
  to_email text NOT NULL,
  accepted_by uuid,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'accepted', 'cancelled', 'reclaimed')),
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL DEFAULT (now() + interval '7 days'),
  accepted_at timestamptz
);
GRANT SELECT ON public.host_transfer_requests TO authenticated;
GRANT ALL ON public.host_transfer_requests TO service_role;
ALTER TABLE public.host_transfer_requests ENABLE ROW LEVEL SECURITY;
CREATE POLICY host_transfer_requests_party_read ON public.host_transfer_requests FOR SELECT TO authenticated
USING (from_user_id = auth.uid() OR lower(to_email) = lower(coalesce(auth.jwt() ->> 'email', '')));
CREATE UNIQUE INDEX host_transfer_one_pending_per_host ON public.host_transfer_requests (host_id) WHERE status = 'pending';
CREATE INDEX host_transfer_requests_recipient_idx ON public.host_transfer_requests (lower(to_email), created_at DESC) WHERE status = 'pending';
CREATE INDEX host_transfer_requests_sender_idx ON public.host_transfer_requests (from_user_id, created_at DESC);

INSERT INTO public.host_slug_aliases (alias_slug, host_id)
SELECT lower(h.slug), h.id FROM public.hosts h
ON CONFLICT (alias_slug) DO NOTHING;
INSERT INTO public.static_page_slug_aliases (alias_slug, page_key)
SELECT lower(s.slug), s.key FROM public.static_pages s
UNION
SELECT lower(s.key), s.key FROM public.static_pages s
ON CONFLICT (alias_slug) DO NOTHING;

UPDATE public.static_pages
SET group_name = CASE
  WHEN lower(slug) IN ('manifesto', 'our-story') THEN 'Our story'
  WHEN lower(slug) IN ('use-cases', 'submit-story', 'invite') THEN 'Community'
  WHEN host_id IS NOT NULL THEN 'Personal Hostpages'
  ELSE 'Resources'
END
WHERE host_id IS NULL OR group_name = 'Resources';

UPDATE public.hosts SET slug = '__hostme_slug_migration__' || replace(id::text, '-', '');
UPDATE public.hosts SET slug = public.make_slug(name);

CREATE UNIQUE INDEX IF NOT EXISTS hosts_name_ci_key ON public.hosts (lower(trim(name)));
CREATE UNIQUE INDEX IF NOT EXISTS hosts_slug_ci_key ON public.hosts (lower(slug));
CREATE UNIQUE INDEX IF NOT EXISTS static_pages_title_ci_key ON public.static_pages (lower(trim(title)));
CREATE UNIQUE INDEX IF NOT EXISTS static_pages_slug_ci_key ON public.static_pages (lower(slug));

CREATE OR REPLACE FUNCTION public.host_slug_before_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_slug text;
BEGIN
  v_slug := public.make_slug(NEW.name);
  IF v_slug IN ('write', 'messages', 'payouts', 'embed', 'page', 'pages', 'auth', 'payment-success', 'api', 'favicon-ico', 'robots-txt') THEN
    RAISE EXCEPTION 'name_reserved';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.hosts h
    WHERE h.id <> NEW.id AND (lower(trim(h.name)) = lower(trim(NEW.name)) OR lower(h.slug) = v_slug)
  ) OR EXISTS (
    SELECT 1 FROM public.host_slug_aliases a WHERE a.alias_slug = v_slug AND a.host_id <> NEW.id
  ) THEN
    RAISE EXCEPTION 'name_taken';
  END IF;
  NEW.slug := v_slug;
  RETURN NEW;
END
$$;
CREATE TRIGGER hosts_slug_before_write
BEFORE INSERT OR UPDATE OF name, slug ON public.hosts
FOR EACH ROW EXECUTE FUNCTION public.host_slug_before_write();

CREATE OR REPLACE FUNCTION public.host_slug_alias_after_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF OLD.slug IS DISTINCT FROM NEW.slug THEN
    INSERT INTO public.host_slug_aliases (alias_slug, host_id)
    VALUES (lower(OLD.slug), OLD.id)
    ON CONFLICT (alias_slug) DO NOTHING;
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER hosts_slug_alias_after_update
AFTER UPDATE OF slug ON public.hosts
FOR EACH ROW EXECUTE FUNCTION public.host_slug_alias_after_update();

CREATE OR REPLACE FUNCTION public.static_page_slug_alias_after_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF OLD.slug IS DISTINCT FROM NEW.slug THEN
    INSERT INTO public.static_page_slug_aliases (alias_slug, page_key)
    VALUES (lower(OLD.slug), OLD.key)
    ON CONFLICT (alias_slug) DO NOTHING;
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER static_pages_slug_alias_after_update
AFTER UPDATE OF slug ON public.static_pages
FOR EACH ROW EXECUTE FUNCTION public.static_page_slug_alias_after_update();

CREATE OR REPLACE FUNCTION public.find_host_by_name(p_name text, p_exclude uuid DEFAULT NULL)
RETURNS TABLE(id uuid, slug text, name text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  WITH query_name AS (
    SELECT lower(trim(coalesce(p_name, ''))) AS normalized_name, public.make_slug(p_name) AS candidate_slug
  )
  SELECT h.id, h.slug, h.name
  FROM public.hosts h, query_name q
  WHERE q.normalized_name <> '' AND (lower(trim(h.name)) = q.normalized_name OR lower(h.slug) = q.candidate_slug)
    AND (p_exclude IS NULL OR h.id <> p_exclude)
  UNION ALL
  SELECT h.id, h.slug, h.name
  FROM public.host_slug_aliases a
  JOIN public.hosts h ON h.id = a.host_id
  CROSS JOIN query_name q
  WHERE q.normalized_name <> '' AND a.alias_slug = q.candidate_slug
    AND (p_exclude IS NULL OR h.id <> p_exclude)
  LIMIT 1
$$;
GRANT EXECUTE ON FUNCTION public.find_host_by_name(text, uuid) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.ensure_host_page(p_host uuid)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE h record; v_slug text; v_key text := 'h-' || replace(p_host::text, '-', '');
BEGIN
  SELECT * INTO h FROM public.hosts WHERE id = p_host;
  IF h.id IS NULL OR NOT public.owns_host(p_host) THEN RETURN NULL; END IF;
  SELECT slug INTO v_slug FROM public.static_pages WHERE host_id = p_host;
  IF v_slug IS NOT NULL THEN RETURN v_slug; END IF;
  v_slug := public.make_slug(h.name);
  IF EXISTS (SELECT 1 FROM public.static_pages WHERE lower(slug) = lower(v_slug) OR lower(key) = lower(v_slug)) THEN
    v_slug := v_slug || '-page';
  END IF;
  INSERT INTO public.static_pages (key, slug, title, subtitle, body, host_id, sort, group_name)
  VALUES (v_key, v_slug, h.name, '', 'Breaking news: ' || h.name || ' is live on Hostme. Visit the Hostpage, meet the community, and discover the new banner.', p_host, 1000, 'Personal Hostpages');
  RETURN v_slug;
END
$$;

CREATE OR REPLACE FUNCTION public.host_name_availability(p_name text, p_exclude uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT CASE WHEN EXISTS (SELECT 1 FROM public.find_host_by_name(p_name, p_exclude))
    THEN (SELECT jsonb_build_object('available', false, 'host', jsonb_build_object('id', f.id, 'slug', f.slug, 'name', f.name)) FROM public.find_host_by_name(p_name, p_exclude) f LIMIT 1)
    ELSE jsonb_build_object('available', true, 'host', NULL) END
$$;
GRANT EXECUTE ON FUNCTION public.host_name_availability(text, uuid) TO anon, authenticated, service_role;
