/**
 * Supabase JWT verification middleware.
 * Verifies the Bearer access token against the project, loads the profile
 * (role/district/active) and attaches a compatible req.user object.
 */
const supabaseAdmin = require("../services/supabaseAdmin");

const CACHE_TTL_MS = 30_000;
const profileCache = new Map(); // userId -> { at, profile }

// Legacy enum value from pre-phase-2 data; translated transparently.
const ROLE_ALIASES = { OFFICER: "AGRICULTURE_OFFICER" };

function resolveRole(...candidates) {
  for (const c of candidates) {
    if (!c) continue;
    return ROLE_ALIASES[c] || c;
  }
  return "FARMER";
}

async function loadProfile(userId) {
  const hit = profileCache.get(userId);
  if (hit && Date.now() - hit.at < CACHE_TTL_MS) return hit.profile;
  const { data: profile } = await supabaseAdmin
    .from("profiles")
    .select("full_name, role, district, phone, preferred_language")
    .eq("id", userId)
    .single();
  const entry = { at: Date.now(), profile: profile || {} };
  profileCache.set(userId, entry);
  return entry.profile;
}

module.exports = async function protect(req, res, next) {
  try {
    const header = req.headers.authorization || "";
    const token = header.startsWith("Bearer ") ? header.slice(7) : null;
    if (!token) return res.status(401).json({ success: false, error: "Not authorized, no token" });

    const { data, error } = await supabaseAdmin.auth.getUser(token);
    if (error || !data?.user) return res.status(401).json({ success: false, error: "Invalid or expired token" });

    const user = data.user;
    const profile = await loadProfile(user.id);

    if (profile.is_active === false)
      return res.status(403).json({ success: false, error: "Account deactivated" });

    req.user = {
      _id: user.id,
      id: user.id,
      email: user.email,
      // Signup metadata carries the role chosen at registration; the hosted
      // profiles trigger defaults every row to FARMER, so prefer metadata.
      role: resolveRole(user.user_metadata?.role, profile.role),
      name: profile.full_name || user.user_metadata?.full_name || "",
      phone: profile.phone || "",
      district: profile.district || "",
      language: profile.preferred_language || "en",
    };
    next();
  } catch (err) {
    res.status(401).json({ success: false, error: "Not authorized" });
  }
};
