import { NavLink, Outlet } from "react-router-dom";
import { envConfig } from "@/config/envConfig";
import { cn } from "@/lib/utils";
import { appRoutes } from "@/routes/appRouteList";

const AppLayout = () => {
  return (
    <div className="flex min-h-screen flex-col md:flex-row">
      <aside className="border-b p-4 md:w-60 md:border-r md:border-b-0">
        <p className="mb-4 text-lg font-semibold text-primary">
          {envConfig.appName}
        </p>
        <nav className="flex gap-1 md:flex-col">
          {appRoutes.map(({ path, title, icon: Icon }) => (
            <NavLink
              key={path}
              to={path}
              end
              className={({ isActive }) =>
                cn(
                  "flex items-center gap-2 rounded-md px-3 py-2 text-sm hover:bg-accent",
                  isActive && "bg-accent font-medium",
                )
              }
            >
              <Icon className="size-4" />
              {title}
            </NavLink>
          ))}
        </nav>
      </aside>
      <main className="flex-1 p-4 md:p-6 lg:p-8">
        <Outlet />
      </main>
    </div>
  );
};

export default AppLayout;
