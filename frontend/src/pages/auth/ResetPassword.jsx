import { useEffect, useState } from "react";
import { Link, useNavigate } from "react-router-dom";
import { ShieldCheck } from "lucide-react";
import AuthLayout, { FormError, FormSuccess } from "../../components/AuthLayout";
import Input from "../../components/Input";
import { Spinner } from "../../components/Spinner";
import { homePathForRole, useAuth } from "../../context/AuthContext";
import { supabase } from "../../lib/supabaseClient";

export default function ResetPassword() {
  const { user, profile, loading } = useAuth();
  const navigate = useNavigate();
  const [password, setPassword] = useState("");
  const [confirm, setConfirm] = useState("");
  const [error, setError] = useState("");
  const [success, setSuccess] = useState(false);
  const [submitting, setSubmitting] = useState(false);

  // Wait until Supabase has exchanged the recovery token for a session.
  if (loading) {
    return (
      <AuthLayout title="Set a new password" subtitle="Verifying your reset link…">
        <div className="flex items-center gap-2 text-sm text-stone-500">
          <Spinner className="h-4 w-4" /> Verifying link…
        </div>
      </AuthLayout>
    );
  }

  if (!user) {
    return (
      <AuthLayout
        title="Link expired"
        subtitle="This password reset link is invalid or has expired."
        footer={
          <Link to="/forgot-password" className="font-semibold text-brand-700 hover:underline">
            Request a new reset link
          </Link>
        }
      >
        <FormError>We couldn't verify your reset session. Request a fresh link and open it in this browser.</FormError>
      </AuthLayout>
    );
  }

  async function handleSubmit(e) {
    e.preventDefault();
    setError("");
    setSuccess(false);
    if (password.length < 6) return setError("Password must be at least 6 characters long.");
    if (password !== confirm) return setError("Passwords do not match.");
    setSubmitting(true);
    try {
      const { error: updErr } = await supabase.auth.updateUser({ password });
      if (updErr) throw updErr;
      setSuccess(true);
      setTimeout(() => navigate(homePathForRole(profile?.role), { replace: true }), 1500);
    } catch (err) {
      setError(err.message);
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <AuthLayout title="Set a new password" subtitle="Choose a strong password you don't use elsewhere.">
      <form onSubmit={handleSubmit} className="space-y-4">
        <FormError>{error}</FormError>
        {success && (
          <FormSuccess>Password updated! Taking you to your dashboard…</FormSuccess>
        )}
        <Input
          label="New password"
          type="password"
          required
          autoComplete="new-password"
          placeholder="Min. 6 characters"
          value={password}
          onChange={(e) => setPassword(e.target.value)}
        />
        <Input
          label="Confirm new password"
          type="password"
          required
          autoComplete="new-password"
          placeholder="Repeat password"
          value={confirm}
          onChange={(e) => setConfirm(e.target.value)}
        />
        <button
          type="submit"
          disabled={submitting || success}
          className="flex w-full items-center justify-center gap-2 rounded-xl bg-brand-600 px-4 py-3.5 text-base font-semibold text-white transition hover:bg-brand-700 active:scale-[0.99] disabled:cursor-not-allowed disabled:opacity-60"
        >
          {!submitting && !success && <ShieldCheck className="h-5 w-5" />}
          {(submitting || success) && <Spinner className="h-5 w-5 text-white" />}
          {success ? "Saved" : submitting ? "Updating…" : "Update password"}
        </button>
      </form>
    </AuthLayout>
  );
}
