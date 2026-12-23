const isDev = (process.env.APP_ENV || "dev") === "dev";

const logger = {
  info: (message: string) => {
    if (isDev) {
      console.info(message);
    }
  },
  error: (message: string, error?: unknown) => {
    console.error(message, error ?? "");
  },
};

export default logger;
