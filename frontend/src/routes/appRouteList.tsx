import type { ReactNode } from "react";
import { LayoutDashboardIcon, type LucideIcon } from "lucide-react";
import Dashboard from "@/pages/Dashboard/Dashboard";

export interface AppRoute {
  path: string;
  title: string;
  icon: LucideIcon;
  element: ReactNode;
}

/* Routes listed here are also shown on the sidebar */
export const appRoutes: AppRoute[] = [
  {
    path: "/",
    title: "Dashboard",
    icon: LayoutDashboardIcon,
    element: <Dashboard />,
  },
];
