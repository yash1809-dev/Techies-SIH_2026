import { Link, useLocation } from "react-router-dom";
import { MailCheck } from "lucide-react";
import AuthLayout from "../../components/AuthLayout";

export default function SignupCheckEmail() {
  const location = useLocation();
  const email = location.state?.email;

  return (
    <AuthLayout
      title="Confirm your email"
      footer={
        <Link to="/login" className="font-semibold text-brand-700 hover:underline">
          Back to login
        </Link>
      }
    >
      <div className="space-y-4 text-center">
        <span className="mx-auto grid h-14 w-14 place-items-center rounded-full bg-brand-100 text-brand-700">
          <MailCheck className="h-7 w-7" />
        </span>
        <p className="text-sm text-stone-600">
          We've sent a confirmation link{email ? <> to <b>{email}</b></> : ""}. Click it to activate your account,
          then log in.
        </p>
        <p className="text-xs text-stone-500">Didn't receive anything? Check your spam folder.</p>
      </div>
    </AuthLayout>
  );
}
