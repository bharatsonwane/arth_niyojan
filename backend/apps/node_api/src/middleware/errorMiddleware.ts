import type { NextFunction, Request, Response } from "express";
import logger from "@src/utils/logger";

export const routeNotFoundMiddleware = (req: Request, res: Response) => {
  res.status(404).json({
    message: `Route not found: ${req.method} ${req.path}`,
  });
};

export const globalErrorMiddleware = (
  error: unknown,
  _req: Request,
  res: Response,
  _next: NextFunction,
) => {
  logger.error("Unhandled error", error);
  res.status(500).json({ message: "Internal server error" });
};
