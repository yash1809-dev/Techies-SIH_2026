import { useState } from "react";
import { Link } from "react-router-dom";
import { MailCheck } from "lucide-react";
import AuthLayout, { FormError, FormSuccess } from "../../components/AuthLayout";
import Input from "../../components/Input";
import { Spinner } from "../../components/Spinner";
import { useAuth } from "../../context/AuthContext";

export default function ForgotPassword() {
  const { resetPassword } = useAuth();
  const [email, setEmail] = useState("");
  const [error, setError] = useState("");
  const [sent, setSent] = useState(false);
  const [submitting, setSubmitting] = useState(false);

  async function handleSubmit(e) {
    e.preventDefault();
    setError("");
    setSubmitting(true);
    try {
      await resetPassword(email.trim());
      setSent(true);
    } catch (err) {
      setError(err.message);
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <AuthLayout
      title="Reset your password"
      subtitle="We'll email you a secure link to set a new password."
      footer={
        <Link to="/login" className="font-semibold text-brand-700 hover:underline">
          Back to login
        </Link>
      }
    >
      {sent ? (
        <div className="space-y-4 text-center">
          <span className="mx-auto grid h-14 w-14 place-items-center rounded-full bg-brand-100 text-brand-700">
            <MailCheck className="h-7 w-7" />
          </span>
          <FormSuccess>
            Check your inbox — we've sent a password reset link to <b>{email}</b>. The link opens the "Set new
            password" page.
          </FormSuccess>
          <p className="text-xs text-stone-500">Didn't get it? Check your spam folder or try again below.</p>
        </div>
      ) : null}

      {!sent && (
        <form onSubmit={handleSubmit} className="space-y-4">
          <FormError>{error}</FormError>
          <Input
            label="Email"
            type="email"
            required
            autoComplete="email"
            placeholder="you@example.com"
            value={email}
            onChange={(e) => setEmail(e.target.value)}
          />
          <button
            type="submit"
            disabled={submitting}
            className="flex w-full items-center justify-center gap-2 rounded-xl bg-brand-600 px-4 py-3.5 text-base font-semibold text-white transition hover:bg-brand-700 active:scale-[0.99] disabled:cursor-not-allowed disabled:opacity-60"
          >
            {submitting && <Spinner className="h-5 w-5 text-white" />}
            {submitting ? "Sending…" : "Send reset link"}
          </button>
        </form>
      )}
      {sent && (
        <button
          type="button"
          onClick={() => setSent(false)}
          className="mt-4 w-full rounded-xl border border-stone-300 px-4 py-3 text-sm font-medium text-stone-700 transition hover:bg-stone-50"
        >
          Use a different email
        </button>
      )}
    </AuthLayout>
  );
}
