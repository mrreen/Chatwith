-- ╔══════════════════════════════════════════════════════════╗
-- ║  VIBE CHAT — SUPABASE DATABASE SETUP                     ║
-- ║  Run this entire file in your Supabase SQL Editor        ║
-- ║  (Project → SQL Editor → New Query → Paste → Run)       ║
-- ╚══════════════════════════════════════════════════════════╝

-- ── 1. PROFILES ──────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS profiles (
  id          UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  display_name TEXT NOT NULL DEFAULT 'User',
  email       TEXT,
  avatar_url  TEXT,
  status      TEXT DEFAULT 'online' CHECK (status IN ('online','away','busy','offline')),
  created_at  TIMESTAMPTZ DEFAULT NOW(),
  updated_at  TIMESTAMPTZ DEFAULT NOW()
);

-- ── 2. CHANNELS ───────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS channels (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name        TEXT NOT NULL UNIQUE,
  description TEXT,
  created_by  UUID REFERENCES profiles(id),
  created_at  TIMESTAMPTZ DEFAULT NOW()
);

-- ── 3. CHANNEL MESSAGES ──────────────────────────────────────
CREATE TABLE IF NOT EXISTS channel_messages (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  channel_id  UUID NOT NULL REFERENCES channels(id) ON DELETE CASCADE,
  sender_id   UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  content     TEXT NOT NULL DEFAULT '',
  file_url    TEXT,
  file_name   TEXT,
  file_size   BIGINT,
  reactions   JSONB DEFAULT '{}',
  reply_to    UUID REFERENCES channel_messages(id),
  edited      BOOLEAN DEFAULT FALSE,
  created_at  TIMESTAMPTZ DEFAULT NOW()
);

-- ── 4. DIRECT MESSAGES ───────────────────────────────────────
CREATE TABLE IF NOT EXISTS direct_messages (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sender_id   UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  receiver_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  content     TEXT NOT NULL DEFAULT '',
  file_url    TEXT,
  file_name   TEXT,
  file_size   BIGINT,
  reactions   JSONB DEFAULT '{}',
  reply_to    UUID REFERENCES direct_messages(id),
  read        BOOLEAN DEFAULT FALSE,
  edited      BOOLEAN DEFAULT FALSE,
  created_at  TIMESTAMPTZ DEFAULT NOW()
);

-- ── 5. INDEXES ────────────────────────────────────────────────
CREATE INDEX IF NOT EXISTS idx_channel_messages_channel ON channel_messages(channel_id, created_at);
CREATE INDEX IF NOT EXISTS idx_dm_sender_receiver ON direct_messages(sender_id, receiver_id, created_at);
CREATE INDEX IF NOT EXISTS idx_dm_receiver_sender ON direct_messages(receiver_id, sender_id, created_at);

-- ── 6. ROW-LEVEL SECURITY ────────────────────────────────────
ALTER TABLE profiles         ENABLE ROW LEVEL SECURITY;
ALTER TABLE channels         ENABLE ROW LEVEL SECURITY;
ALTER TABLE channel_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE direct_messages  ENABLE ROW LEVEL SECURITY;

-- Profiles: anyone logged in can read; only owner can update
CREATE POLICY "profiles_select" ON profiles FOR SELECT TO authenticated USING (true);
CREATE POLICY "profiles_insert" ON profiles FOR INSERT TO authenticated WITH CHECK (id = auth.uid());
CREATE POLICY "profiles_update" ON profiles FOR UPDATE TO authenticated USING (id = auth.uid());

-- Channels: all authenticated users can read/insert
CREATE POLICY "channels_select" ON channels FOR SELECT TO authenticated USING (true);
CREATE POLICY "channels_insert" ON channels FOR INSERT TO authenticated WITH CHECK (created_by = auth.uid());
CREATE POLICY "channels_delete" ON channels FOR DELETE TO authenticated USING (created_by = auth.uid());

-- Channel messages: all authenticated can read/insert; only owner can delete
CREATE POLICY "channel_msgs_select" ON channel_messages FOR SELECT TO authenticated USING (true);
CREATE POLICY "channel_msgs_insert" ON channel_messages FOR INSERT TO authenticated WITH CHECK (sender_id = auth.uid());
CREATE POLICY "channel_msgs_update" ON channel_messages FOR UPDATE TO authenticated USING (sender_id = auth.uid());
CREATE POLICY "channel_msgs_delete" ON channel_messages FOR DELETE TO authenticated USING (sender_id = auth.uid());

-- Direct messages: only sender/receiver can see/send
CREATE POLICY "dm_select" ON direct_messages FOR SELECT TO authenticated
  USING (sender_id = auth.uid() OR receiver_id = auth.uid());
CREATE POLICY "dm_insert" ON direct_messages FOR INSERT TO authenticated
  WITH CHECK (sender_id = auth.uid());
CREATE POLICY "dm_update" ON direct_messages FOR UPDATE TO authenticated
  USING (sender_id = auth.uid() OR receiver_id = auth.uid());
CREATE POLICY "dm_delete" ON direct_messages FOR DELETE TO authenticated
  USING (sender_id = auth.uid());

-- ── 7. AUTO-CREATE PROFILE ON SIGNUP ────────────────────────
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER AS $$
BEGIN
  INSERT INTO public.profiles (id, display_name, email)
  VALUES (
    NEW.id,
    COALESCE(NEW.raw_user_meta_data->>'display_name', split_part(NEW.email, '@', 1)),
    NEW.email
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

CREATE OR REPLACE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- ── 8. REALTIME ───────────────────────────────────────────────
-- Enable realtime for these tables in Supabase dashboard:
-- Database → Replication → Tables → toggle on: channel_messages, direct_messages, profiles
-- (Or run these if using Supabase CLI)
ALTER PUBLICATION supabase_realtime ADD TABLE channel_messages;
ALTER PUBLICATION supabase_realtime ADD TABLE direct_messages;
ALTER PUBLICATION supabase_realtime ADD TABLE profiles;

-- ── 9. STORAGE BUCKETS ───────────────────────────────────────
-- Run these or create them manually in Storage tab:

INSERT INTO storage.buckets (id, name, public)
VALUES ('chat-files', 'chat-files', true)
ON CONFLICT DO NOTHING;

INSERT INTO storage.buckets (id, name, public)
VALUES ('avatars', 'avatars', true)
ON CONFLICT DO NOTHING;

-- Storage policies for chat-files
CREATE POLICY "chat_files_select" ON storage.objects FOR SELECT TO authenticated USING (bucket_id = 'chat-files');
CREATE POLICY "chat_files_insert" ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id = 'chat-files' AND auth.uid()::text = (storage.foldername(name))[1]);
CREATE POLICY "chat_files_delete" ON storage.objects FOR DELETE TO authenticated USING (bucket_id = 'chat-files' AND auth.uid()::text = (storage.foldername(name))[1]);

-- Storage policies for avatars
CREATE POLICY "avatars_select" ON storage.objects FOR SELECT TO authenticated USING (bucket_id = 'avatars');
CREATE POLICY "avatars_insert" ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id = 'avatars' AND auth.uid()::text = (storage.foldername(name))[1]);
CREATE POLICY "avatars_update" ON storage.objects FOR UPDATE TO authenticated USING (bucket_id = 'avatars' AND auth.uid()::text = (storage.foldername(name))[1]);

-- ── DONE! ─────────────────────────────────────────────────────
-- Your database is ready. Now fill in js/config.js with your
-- Supabase URL and anon key and deploy!
