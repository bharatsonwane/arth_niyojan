import { HashRouter } from "react-router-dom";
import { Toaster } from "sonner";
import AppRoutes from "@/routes/AppRoutes";

const App = () => {
  return (
    <HashRouter>
      <AppRoutes />
      <Toaster richColors />
    </HashRouter>
  );
};

export default App;
