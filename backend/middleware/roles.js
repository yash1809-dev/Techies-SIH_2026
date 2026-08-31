// Role-based authorization. Requires req.user (set by middleware/auth.js protect).
const authorize = (...roles) => (req, res, next) => {
  if (!req.user) return res.status(401).json({ success: false, error: "Not authorized" });
  if (roles.length && !roles.includes(req.user.role)) {
    return res.status(403).json({ success: false, error: "Forbidden for your role" });
  }
  next();
};

module.exports = { authorize };
