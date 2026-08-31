const { createClient } = require("@supabase/supabase-js");

const url = process.env.SUPABASE_URL;
const key = process.env.SUPABASE_SECRET_KEY;

if (!url || !key) {
  console.warn("[supabaseAdmin] Missing SUPABASE_URL / SUPABASE_SECRET_KEY — auth will reject all requests.");
}

module.exports = createClient(url || "http://localhost:0", key || "public-anon-key-placeholder", {
  auth: { autoRefreshToken: false, persistSession: false },
});
