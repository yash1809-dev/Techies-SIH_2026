import { createContext, useContext, useEffect, useMemo, useState, useCallback } from "react";
import { supabase } from "../lib/supabaseClient";

const AuthContext = createContext(null);

export const ROLES = {
  FARMER: "FARMER",
  EXTENSION_WORKER: "EXTENSION_WORKER",
  AGRICULTURE_OFFICER: "AGRICULTURE_OFFICER",
  EXPERT: "EXPERT",
  ADMIN: "ADMIN",
};

export const FARMER_ROLES = [ROLES.FARMER];
// Interim: EXTENSION_WORKER shares the analytics shell until its dedicated
// dashboard ships (Phase 2, Section 1a).
export const OFFICER_ROLES = [ROLES.AGRICULTURE_OFFICER, ROLES.EXPERT, ROLES.ADMIN, ROLES.EXTENSION_WORKER];

export function homePathForRole(role) {
  if (role === ROLES.FARMER) return "/farmer";
  return "/officer";
}

async function fetchProfile(userId) {
  const { data, error } = await supabase.from("profiles").select("*").eq("id", userId).single();
  if (error) {
    console.error("Failed to load profile:", error.message);
    return null;
  }
  return data;
}

export function AuthProvider({ children }) {
  // `authUser` is the raw Supabase user; `profile` is the public.profiles row.
  const [authUser, setAuthUser] = useState(null);
  const [profile, setProfile] = useState(null);
  const [loading, setLoading] = useState(true);

  // Augmented user: raw auth user plus convenience `name` / `role` fields that
  // layouts and pages can use directly.
  const user = useMemo(() => {
    if (!authUser) return null;
    return {
      ...authUser,
      name: profile?.full_name ?? authUser.user_metadata?.full_name ?? "User",
      // Signup metadata carries the role chosen at registration; the hosted
      // profiles trigger defaults every row to FARMER, so prefer metadata.
      role: authUser.user_metadata?.role ?? profile?.role ?? null,
    };
  }, [authUser, profile]);

  useEffect(() => {
    let mounted = true;

    supabase.auth
      .getSession()
      .then(async ({ data: { session } }) => {
        if (!mounted) return;
        setAuthUser(session?.user ?? null);
        setProfile(session?.user ? await fetchProfile(session.user.id) : null);
      })
      .finally(() => {
        if (mounted) setLoading(false);
      });

    // NOTE: keep this callback synchronous — awaiting inside onAuthStateChange
    // can deadlock supabase-js's internal emitter.
    const { data: { subscription } } = supabase.auth.onAuthStateChange((_event, session) => {
      if (!mounted) return;
      setAuthUser(session?.user ?? null);
      if (session?.user) {
        fetchProfile(session.user.id).then((p) => mounted && setProfile(p));
      } else {
        setProfile(null);
      }
    });

    return () => {
      mounted = false;
      subscription.unsubscribe();
    };
  }, []);

  /** supabase.auth.signUp with profile metadata. Returns { needsEmailConfirmation }. */
  const signUp = useCallback(async (email, password, { full_name, role }) => {
    const { data, error } = await supabase.auth.signUp({
      email,
      password,
      options: { data: { full_name, role } },
    });
    if (error) throw error;
    return { needsEmailConfirmation: !data.session };
  }, []);

  /** Password login used by both signIn()/login() callers. Resolves after the profile row is loaded. */
  const signInWithPassword = useCallback(async (email, password) => {
    const { data, error } = await supabase.auth.signInWithPassword({ email, password });
    if (error) throw error;
    const p = await fetchProfile(data.user.id);
    return {
      id: data.user.id,
      email: data.user.email,
      name: p?.full_name ?? data.user.user_metadata?.full_name ?? "User",
      role: data.user.user_metadata?.role ?? p?.role ?? "FARMER",
    };
  }, []);

  const signOut = useCallback(async () => {
    const { error } = await supabase.auth.signOut();
    if (error) throw error;
  }, []);

  const resetPassword = useCallback(async (email) => {
    const { error } = await supabase.auth.resetPasswordForEmail(email, {
      redirectTo: `${window.location.origin}/reset-password`,
    });
    if (error) throw error;
  }, []);

  const updateProfile = useCallback(
    async (fields) => {
      if (!authUser) throw new Error("Not signed in");
      const updates = {};
      for (const key of ["full_name", "phone", "district", "state", "preferred_language"]) {
        if (key in fields && fields[key] != null) updates[key] = fields[key];
      }
      const { error } = await supabase.from("profiles").update(updates).eq("id", authUser.id);
      if (error) throw error;
      setProfile((prev) => ({ ...(prev ?? { id: authUser.id }), ...updates }));
    },
    [authUser]
  );

  /**
   * Compatibility alias expected by pages/auth/Login.jsx:
   * login(email, password) -> user object with top-level `.role`.
   */
  const login = useCallback((email, password) => signInWithPassword(email, password), [signInWithPassword]);

  /** Compatibility alias for AppShell / layouts: logout(). */
  const logout = useCallback(() => signOut(), [signOut]);

  /**
   * Compatibility API expected by pages/auth/Register.jsx:
   * register({ name, email, phone, password, role, district }) -> { role, ... }
   */
  const register = useCallback(
    async ({ name, email, phone, password, role, district }) => {
      const { data, error } = await supabase.auth.signUp({
        email,
        password,
        options: { data: { full_name: name, role } },
      });
      if (error) throw error;
      // If a session exists right away (email confirmation disabled), persist
      // the extra fields the trigger didn't receive.
      if (data.session && (phone || district)) {
        const extras = {};
        if (phone) extras.phone = phone;
        if (district) extras.district = district;
        const { error: updErr } = await supabase.from("profiles").update(extras).eq("id", data.user.id);
        if (!updErr) setProfile((prev) => ({ ...(prev ?? {}), ...extras }));
      }
      return {
        id: data.user?.id,
        email,
        name,
        role,
        needsEmailConfirmation: !data.session,
      };
    },
    []
  );

  const value = useMemo(
    () => ({
      user,
      profile,
      loading,
      // canonical API
      signUp,
      signIn: (email, password) => signInWithPassword(email, password),
      signOut,
      resetPassword,
      updateProfile,
      // compatibility aliases
      login,
      logout,
      register,
    }),
    [user, profile, loading, signUp, signInWithPassword, signOut, resetPassword, updateProfile, login, logout, register]
  );

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}

export function useAuth() {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error("useAuth must be used inside <AuthProvider>");
  return ctx;
}
