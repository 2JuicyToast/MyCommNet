DO $migration$
BEGIN
    ALTER TABLE public.community_groups
        ALTER COLUMN description SET DEFAULT '',
        ALTER COLUMN description SET NOT NULL,
        ALTER COLUMN category SET DEFAULT 'Community',
        ALTER COLUMN category SET NOT NULL;

    ALTER TABLE public.conversations
        ALTER COLUMN user1_id SET NOT NULL,
        ALTER COLUMN user2_id SET NOT NULL;

    ALTER TABLE public.profiles
        ALTER COLUMN updated_at SET NOT NULL;
END;
$migration$;