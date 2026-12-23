import type { Request, Response } from "express";
import { envConfig } from "@src/config/envConfig";

export const getHealth = (_req: Request, res: Response) => {
  res.status(200).json({
    status: "ok",
    app: "Arth Niyojan",
    env: envConfig.server.APP_ENV,
  });
};
