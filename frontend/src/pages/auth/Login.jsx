import { useState } from "react";
import { Link, useNavigate } from "react-router-dom";
import { Leaf } from "lucide-react";
import { useTranslation } from "react-i18next";
import { useAuth } from "../../context/AuthContext";
import { Button, Card } from "../../components/ui";
import LanguageSwitcher from "../../components/LanguageSwitcher";
import ThemeToggle from "../../components/ThemeToggle";

export default function Login() {
  const { t } = useTranslation();
  const { login } = useAuth();
  const navigate = useNavigate();
  const [email, setEmail] = useState("farmer@demo.com");
  const [password, setPassword] = useState("Demo@1234");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  const submit = async (e) => {
    e.preventDefault();
    setBusy(true); setError("");
    try {
      const u = await login(email, password);
      navigate(u.role === "AGRICULTURE_OFFICER" || u.role === "EXPERT" ? "/officer" : "/farmer");
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="min-h-screen flex items-center justify-center bg-gradient-to-br from-brand-50 via-white to-stone-100 p-4">
      <Card className="w-full max-w-md p-8">
        <div className="flex items-center justify-between mb-6">
          <div className="flex items-center gap-3">
            <span className="h-11 w-11 rounded-2xl bg-brand-600 text-white flex items-center justify-center"><Leaf size={24} /></span>
            <div>
              <h1 className="text-lg font-extrabold">{t("common.appName")}</h1>
              <p className="text-xs text-stone-400">AI-Powered Crop Health Management</p>
            </div>
          </div>
          <div className="flex items-center gap-2">
            <LanguageSwitcher />
            <ThemeToggle />
          </div>
        </div>

        <form onSubmit={submit} className="space-y-4">
          <label className="block">
            <span className="text-sm font-semibold text-stone-600">{t("common.email")}</span>
            <input type="email" required value={email} onChange={(e) => setEmail(e.target.value)}
              className="mt-1 w-full rounded-xl border border-stone-200 px-4 py-3 focus:outline-none focus:ring-2 focus:ring-brand-500" />
          </label>
          <label className="block">
            <span className="text-sm font-semibold text-stone-600">{t("common.password")}</span>
            <input type="password" required value={password} onChange={(e) => setPassword(e.target.value)}
              className="mt-1 w-full rounded-xl border border-stone-200 px-4 py-3 focus:outline-none focus:ring-2 focus:ring-brand-500" />
          </label>
          {error && <p className="text-sm text-red-600 bg-red-50 rounded-xl px-3 py-2">{error}</p>}
          <Button size="lg" className="w-full" disabled={busy}>{busy ? t("common.loading") : t("common.login")}</Button>
        </form>

        <div className="mt-5 grid grid-cols-2 gap-2 text-xs">
          <button onClick={() => { setEmail("farmer@demo.com"); setPassword("Demo@1234"); }} className="rounded-xl bg-stone-50 border border-stone-200 px-3 py-2 hover:bg-brand-50">
            👨‍🌾 Farmer demo
          </button>
          <button onClick={() => { setEmail("officer@demo.com"); setPassword("Demo@1234"); }} className="rounded-xl bg-stone-50 border border-stone-200 px-3 py-2 hover:bg-brand-50">
            🧑‍💼 Officer demo
          </button>
        </div>
        <p className="mt-4 text-center text-xs text-stone-400">
          {t("common.demoHint")} · <Link to="/register" className="text-brand-700 font-semibold">{t("common.register")}</Link>
        </p>
      </Card>
    </div>
  );
}
