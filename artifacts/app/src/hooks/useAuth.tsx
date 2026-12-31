import { createContext, useContext, useEffect, useState, type ReactNode } from "react";
import type { User, Session } from "@supabase/supabase-js";
import { supabase } from "@/lib/supabase";

export type Profile = {
  id: string;
  full_name: string | null;
  username: string | null;
  onboarding_complete: boolean | null;
  bio: string | null;
  location: string | null;
  verified_hours: number | null;
  events_attended: number | null;
  avatar_url: string | null;
  banner_url: string | null;
  links: { label: string; url: string }[] | null;
  headline: string | null;
  pass_intro: string | null;
  pass_visibility: {
    headline?: boolean;
    intro?: boolean;
    skills?: boolean;
    stats?: boolean;
  } | null;
  selected_skills: string[] | null;
};

type AuthContextType = {
  user: User | null;
  profile: Profile | null;
  session: Session | null;
  loading: boolean;
  signUp: (email: string, password: string, fullName: string, username?: string) => Promise<{ error: Error | null; session: import("@supabase/supabase-js").Session | null }>;
  signIn: (email: string, password: string) => Promise<{ error: Error | null }>;
  signOut: () => Promise<void>;
  refreshProfile: () => Promise<void>;
};

const AuthContext = createContext<AuthContextType | null>(null);

export function AuthProvider({ children }: { children: ReactNode }) {
  const [user, setUser] = useState<User | null>(null);
  const [profile, setProfile] = useState<Profile | null>(null);
  const [session, setSession] = useState<Session | null>(null);
  const [loading, setLoading] = useState(true);

  async function fetchProfile(userId: string) {
    const { data, error } = await supabase.from("profiles").select("*").eq("id", userId).single();
    if (!error && data) setProfile(data as Profile);
  }

  async function refreshProfile() {
    if (user) await fetchProfile(user.id);
  }

  useEffect(() => {
    supabase.auth.getSession().then(({ data: { session } }) => {
      setSession(session);
      setUser(session?.user ?? null);
      if (session?.user) {
        fetchProfile(session.user.id).finally(() => setLoading(false));
      } else {
        setLoading(false);
      }
    });

    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange((_event, session) => {
      setSession(session);
      setUser(session?.user ?? null);
      if (session?.user) {
        fetchProfile(session.user.id);
      } else {
        setProfile(null);
      }
    });

    return () => subscription.unsubscribe();
  }, []);

  async function signUp(email: string, password: string, fullName: string, username?: string) {
    const { data, error } = await supabase.auth.signUp({
      email,
      password,
      options: { data: { full_name: fullName, username: username ?? null } },
    });

    if (!error && data.user && username) {
      await supabase.from("profiles").upsert({
        id: data.user.id,
        full_name: fullName,
        username,
      }, { onConflict: "id" });
    }

    return { error, session: data.session };
  }

  async function signIn(identifier: string, password: string) {
    const value = identifier.trim();

    // "name@example.com" is an email; "name" or "@name" is a username.
    if (value.indexOf("@") > 0) {
      const { error } = await supabase.auth.signInWithPassword({ email: value, password });
      return { error };
    }

    const { data, error } = await supabase.functions.invoke("username-login", {
      body: { username: value, password },
    });
    if (error) {
      const status = (error as { context?: { status?: number } })?.context?.status;
      if (status === 429) {
        return { error: new Error("Too many sign-in attempts. Please wait a moment and try again.") };
      }
      return { error: new Error("Could not sign in. Check your username and password.") };
    }

    if (
      !data ||
      typeof data.access_token !== "string" ||
      !data.access_token ||
      typeof data.refresh_token !== "string" ||
      !data.refresh_token
    ) {
      return { error: new Error("Could not sign in. Check your username and password.") };
    }

    const { error: sessionError } = await supabase.auth.setSession({
      access_token: data.access_token,
      refresh_token: data.refresh_token,
    });
    return { error: sessionError };
  }

  async function signOut() {
    await supabase.auth.signOut();
  }

  return (
    <AuthContext.Provider
      value={{ user, profile, session, loading, signUp, signIn, signOut, refreshProfile }}
    >
      {children}
    </AuthContext.Provider>
  );
}

const defaultAuthContext: AuthContextType = {
  user: null,
  profile: null,
  session: null,
  loading: true,
  signUp: async () => ({ error: null, session: null }),
  signIn: async () => ({ error: null }),
  signOut: async () => {},
  refreshProfile: async () => {},
};

export function useAuth() {
  const ctx = useContext(AuthContext);
  return ctx ?? defaultAuthContext;
}
