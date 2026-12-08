import { z } from "zod";

export const userSchema = z.object({
  id: z.number(),
  name: z.string(),
  email: z.email(),
  role: z.string(),
});

export type User = z.infer<typeof userSchema>;
