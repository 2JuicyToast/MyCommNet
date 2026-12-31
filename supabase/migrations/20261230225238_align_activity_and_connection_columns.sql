DO $migration$
BEGIN
    -- Community service records
    ALTER TABLE public.community_service_records
        ADD COLUMN organization_name text NOT NULL,
        ADD COLUMN service_date date NOT NULL DEFAULT CURRENT_DATE,
        ADD COLUMN approved_at timestamptz,
        ADD COLUMN approved_by uuid;

    -- Event attendance
    ALTER TABLE public.event_attendance
        ADD COLUMN event_name text NOT NULL,
        ADD COLUMN attended_at timestamptz NOT NULL DEFAULT now(),
        ADD COLUMN verified_at timestamptz,
        ADD COLUMN verified_by uuid;

    -- User connections
    ALTER TABLE public.user_connections
        ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now();

    -- Group memberships: retain created_at for compatibility.
    ALTER TABLE public.group_memberships
        ADD COLUMN joined_at timestamptz NOT NULL DEFAULT now();
END;
$migration$;
