import { Route, Routes } from "react-router-dom";
import AppLayout from "@/components/app-layout";
import NotFound from "@/pages/NotFound/NotFound";
import { appRoutes } from "./appRouteList";

const AppRoutes = () => {
  return (
    <Routes>
      <Route element={<AppLayout />}>
        {appRoutes.map(({ path, element }) => (
          <Route key={path} path={path} element={element} />
        ))}
      </Route>
      <Route path="*" element={<NotFound />} />
    </Routes>
  );
};

export default AppRoutes;
