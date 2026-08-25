import { useEffect, useState } from "react";
import { Link, useNavigate } from "react-router-dom";
import { Check, Sprout, UserCog, ClipboardList, GraduationCap } from "lucide-react";
import AuthLayout, { FormError } from "../../components/AuthLayout";
import Input from "../../components/Input";
import { Spinner } from "../../components/Spinner";
import { ROLES, homePathForRole, useAuth } from "../../context/AuthContext";

const ROLE_CARDS = [
  { role: ROLES.FARMER, label: "I'm a Farmer", icon: Sprout, blurb: "Scan crops, get alerts & action plans" },
  { role: ROLES.EXTENSION_WORKER, label: "I'm an Extension Worker", icon: UserCog, blurb: "Support farmers in the field" },
  { role: ROLES.AGRICULTURE_OFFICER, label: "I'm an Agriculture Officer", icon: ClipboardList, blurb: "Monitor hotspots & high-risk farms" },
  { role: ROLES.EXPERT, label: "I'm an Expert", icon: GraduationCap, blurb: "Verify cases & advise treatments" },
];

function friendlyError(message = "") {
  if (message.includes("already registered") || message.includes("already been registered"))
    return "This email is already registered — try logging in instead.";
  if (message.includes("Password should be at least"))
    return "Password must be at least 6 characters long.";
  if (message.includes("Unable to validate email")) return "Please enter a valid email address.";
  if (message.includes("Too many requests") || message.includes("rate limit"))
    return "Too many attempts. Please wait a minute and try again.";
  return message;
}

export default function Signup() {
  const { user, profile, loading, signUp } = useAuth();
  const navigate = useNavigate();
  const [form, setForm] = useState({ full_name: "", email: "", password: "", confirm: "" });
  const [role, setRole] = useState(ROLES.FARMER);
  const [error, setError] = useState("");
  const [submitting, setSubmitting] = useState(false);

  useEffect(() => {
    if (!loading && user && profile) navigate(homePathForRole(profile.role), { replace: true });
  }, [loading, user, profile, navigate]);

  const set = (key) => (e) => setForm((f) => ({ ...f, [key]: e.target.value }));

  function validate() {
    if (!form.full_name.trim()) return "Please enter your full name.";
    if (form.password.length < 6) return "Password must be at least 6 characters long.";
    if (form.password !== form.confirm) return "Passwords do not match.";
    return "";
  }

  async function handleSubmit(e) {
    e.preventDefault();
    setError("");
    const problem = validate();
    if (problem) return setError(problem);
    setSubmitting(true);
    try {
      const { needsEmailConfirmation } = await signUp(form.email.trim(), form.password, {
        full_name: form.full_name.trim(),
        role,
      });
      if (needsEmailConfirmation) {
        navigate("/signup/check-email", { state: { email: form.email.trim() }, replace: true });
      }
      // If email confirmation is disabled, onAuthStateChange fires and the
      // redirect above/effect sends the user straight to their dashboard.
    } catch (err) {
      setError(friendlyError(err.message));
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <AuthLayout
      title="Create your account"
      subtitle="Join KrishiSetu AI — healthy crops start here."
      footer={
        <>
          Already have an account?{" "}
          <Link to="/login" className="font-semibold text-brand-700 hover:underline">
            Login
          </Link>
        </>
      }
    >
      <form onSubmit={handleSubmit} className="space-y-4">
        <FormError>{error}</FormError>
        <Input
          label="Full name"
          required
          autoComplete="name"
          placeholder="e.g. Ramesh Patil"
          value={form.full_name}
          onChange={set("full_name")}
        />
        <Input
          label="Email"
          type="email"
          required
          autoComplete="email"
          placeholder="you@example.com"
          value={form.email}
          onChange={set("email")}
        />
        <div className="grid gap-4 sm:grid-cols-2">
          <Input
            label="Password"
            type="password"
            required
            autoComplete="new-password"
            placeholder="Min. 6 characters"
            value={form.password}
            onChange={set("password")}
          />
          <Input
            label="Confirm password"
            type="password"
            required
            autoComplete="new-password"
            placeholder="Repeat password"
            value={form.confirm}
            onChange={set("confirm")}
          />
        </div>

        <fieldset>
          <legend className="mb-1.5 block text-sm font-medium text-stone-700">I am signing up as</legend>
          <div className="grid grid-cols-2 gap-2.5">
            {ROLE_CARDS.map(({ role: r, label, icon: Icon, blurb }) => {
              const active = role === r;
              return (
                <button
                  key={r}
                  type="button"
                  onClick={() => setRole(r)}
                  aria-pressed={active}
                  className={`relative rounded-2xl border-2 p-3.5 text-left transition active:scale-[0.98] ${
                    active
                      ? "border-brand-600 bg-brand-50 shadow-card"
                      : "border-stone-200 bg-white hover:border-brand-300"
                  }`}
                >
                  {active && (
                    <span className="absolute right-2 top-2 grid h-5 w-5 place-items-center rounded-full bg-brand-600 text-white">
                      <Check className="h-3.5 w-3.5" />
                    </span>
                  )}
                  <Icon className={`h-7 w-7 ${active ? "text-brand-700" : "text-stone-400"}`} />
                  <p className={`mt-2 text-sm font-semibold leading-tight ${active ? "text-brand-800" : ""}`}>{label}</p>
                  <p className="mt-0.5 text-xs text-stone-500">{blurb}</p>
                </button>
              );
            })}
          </div>
        </fieldset>

        <button
          type="submit"
          disabled={submitting}
          className="flex w-full items-center justify-center gap-2 rounded-xl bg-brand-600 px-4 py-3.5 text-base font-semibold text-white transition hover:bg-brand-700 active:scale-[0.99] disabled:cursor-not-allowed disabled:opacity-60"
        >
          {submitting && <Spinner className="h-5 w-5 text-white" />}
          {submitting ? "Creating account…" : "Create account"}
        </button>
      </form>
    </AuthLayout>
  );
}
