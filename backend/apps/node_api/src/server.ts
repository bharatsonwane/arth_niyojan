import cors from "cors";
import express from "express";
import helmet from "helmet";
import { envConfig } from "./config/envConfig";
import {
  globalErrorMiddleware,
  routeNotFoundMiddleware,
} from "./middleware/errorMiddleware";
import apiRoutes from "./routes/routes";
import logger from "./utils/logger";

const app = express();
const PORT = envConfig.server.API_PORT;

app.use(helmet({ contentSecurityPolicy: false }));
app.use(
  cors({
    origin: envConfig.server.FRONTEND_URL,
    credentials: true,
  }),
);
app.use(express.json());
app.use(express.urlencoded({ extended: true }));
app.use(express.static("public"));

app.use(apiRoutes);
app.use(routeNotFoundMiddleware);
app.use(globalErrorMiddleware);

app.listen(PORT, () => {
  logger.info(`Arth Niyojan node_api running on http://localhost:${PORT}`);
  logger.info(`Health check: http://localhost:${PORT}/api/health`);
});
