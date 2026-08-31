import { Link } from "react-router-dom";
import { ShieldAlert } from "lucide-react";
import { useAuth } from "../../context/AuthContext";
import RoleBadge, { ROLE_LABELS } from "../../components/RoleBadge";

export default function NotAuthorized() {
  const { signOut, profile } = useAuth();

  return (
    <div className="flex min-h-screen flex-col items-center justify-center bg-stone-50 px-4 text-center">
      <span className="grid h-16 w-16 place-items-center rounded-full bg-amber-100 text-amber-700">
        <ShieldAlert className="h-8 w-8" />
      </span>
      <h1 className="mt-4 text-2xl font-bold">Not authorized</h1>
      <p className="mt-2 max-w-sm text-sm text-stone-600">
        Your account{profile?.role ? <> (<RoleBadge role={profile.role} />)</> : ""} doesn't have access to that page.
        {profile?.role && (
          <>
            {" "}
            As a {ROLE_LABELS[profile.role]}, head back to your own dashboard.
          </>
        )}
      </p>
      <div className="mt-6 flex gap-3">
        <Link
          to="/redirect"
          className="rounded-xl bg-brand-600 px-5 py-3 font-semibold text-white transition hover:bg-brand-700"
        >
          Go to my dashboard
        </Link>
        <button
          type="button"
          onClick={() => signOut()}
          className="rounded-xl border border-stone-300 px-5 py-3 font-medium text-stone-700 transition hover:bg-stone-100"
        >
          Log out
        </button>
      </div>
    </div>
  );
}
