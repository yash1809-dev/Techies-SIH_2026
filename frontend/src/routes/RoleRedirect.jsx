import { Navigate } from "react-router-dom";
import { FullPageSpinner } from "../components/Spinner";
import { homePathForRole, useAuth } from "../context/AuthContext";

/** Sends the user to their role's dashboard, or to /login when signed out. */
export default function RoleRedirect() {
  const { user, profile, loading } = useAuth();

  if (loading) return <FullPageSpinner />;
  if (!user) return <Navigate to="/login" replace />;
  if (!profile) return <FullPageSpinner />;
  return <Navigate to={homePathForRole(profile.role)} replace />;
}
