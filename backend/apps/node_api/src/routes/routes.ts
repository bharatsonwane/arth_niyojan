import { Router } from "express";
import healthRoutes from "./system/health.routes";

const apiRoutes = Router();

apiRoutes.use("/api", healthRoutes);

export default apiRoutes;
