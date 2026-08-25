import { useState } from "react";
import { Link, useNavigate } from "react-router-dom";
import { Leaf } from "lucide-react";
import { useTranslation } from "react-i18next";
import { useAuth } from "../../context/AuthContext";
import { Button, Card } from "../../components/ui";

export default function Register() {
  const { t } = useTranslation();
  const { register } = useAuth();
  const navigate = useNavigate();
  const [form, setForm] = useState({ name: "", email: "", phone: "", password: "", role: "FARMER", district: "" });
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const set = (k) => (e) => setForm({ ...form, [k]: e.target.value });

  const submit = async (e) => {
    e.preventDefault();
    setBusy(true); setError("");
    try {
      const u = await register(form);
      navigate(u.role === "AGRICULTURE_OFFICER" ? "/officer" : "/farmer");
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="min-h-screen flex items-center justify-center bg-gradient-to-br from-brand-50 to-stone-100 p-4">
      <Card className="w-full max-w-md p-8">
        <div className="flex items-center gap-3 mb-6">
          <span className="h-11 w-11 rounded-2xl bg-brand-600 text-white flex items-center justify-center"><Leaf size={24} /></span>
          <h1 className="text-lg font-extrabold">{t("common.register")} — KrishiSetu AI</h1>
        </div>
        <form onSubmit={submit} className="space-y-3">
          {[["name", t("common.name"), "text"], ["email", t("common.email"), "email"], ["phone", t("common.phone"), "tel"], ["password", t("common.password"), "password"], ["district", "District", "text"]].map(([k, label, type]) => (
            <label key={k} className="block">
              <span className="text-sm font-semibold text-stone-600">{label}</span>
              <input required={k !== "phone" && k !== "district"} type={type} value={form[k]} onChange={set(k)}
                className="mt-1 w-full rounded-xl border border-stone-200 px-4 py-2.5 focus:outline-none focus:ring-2 focus:ring-brand-500" />
            </label>
          ))}
          <label className="block">
            <span className="text-sm font-semibold text-stone-600">Role</span>
            <select value={form.role} onChange={set("role")} className="mt-1 w-full rounded-xl border border-stone-200 px-4 py-2.5 bg-white">
              {["FARMER", "EXTENSION_WORKER", "AGRICULTURE_OFFICER", "EXPERT"].map((r) => <option key={r}>{r}</option>)}
            </select>
          </label>
          {error && <p className="text-sm text-red-600 bg-red-50 rounded-xl px-3 py-2">{error}</p>}
          <Button size="lg" className="w-full" disabled={busy}>{busy ? t("common.loading") : t("common.register")}</Button>
        </form>
        <p className="mt-4 text-center text-xs text-stone-400">
          Already registered? <Link to="/login" className="text-brand-700 font-semibold">{t("common.login")}</Link>
        </p>
      </Card>
    </div>
  );
}
