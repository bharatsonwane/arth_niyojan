import { Router } from "express";
import { getHealth } from "@src/controllers/system/health.controller";

const healthRoutes = Router();

healthRoutes.get("/health", getHealth);

export default healthRoutes;
