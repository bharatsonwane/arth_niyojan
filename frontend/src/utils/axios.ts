import axios from "axios";
import { envConfig } from "@/config/envConfig";
import { store } from "@/redux/store";
import { logout } from "@/redux/slices/userSlice";

const api = axios.create({ baseURL: `${envConfig.apiBaseUrl}/api` });

api.interceptors.request.use((config) => {
  const { token } = store.getState().user;
  if (token) config.headers.Authorization = `Bearer ${token}`;
  return config;
});

api.interceptors.response.use(
  (response) => response,
  (error) => {
    if (error.response?.status === 401) store.dispatch(logout());
    return Promise.reject(error);
  },
);

export const getAxios = () => api;
