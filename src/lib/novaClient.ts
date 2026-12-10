import { chatCalendarApi } from "./api/chatCalendarApi";
import { sessionsApi } from "./api/sessionsApi";
import { agentsAdminApi } from "./api/agentsAdminApi";
import { shelfDevWindowApi } from "./api/shelfDevWindowApi";

export {
  connectNovaRealtime,
  getApiBase,
  isTauriRuntime,
  NOVA_CHAT_STREAM_EVENT,
  NOVA_DEV_EVENT,
  NOVA_ISLAND_FOLD_EVENT,
  NOVA_SHELF_UPDATED_EVENT,
} from "./api/transport";

export const novaApi = {
  ...chatCalendarApi,
  ...sessionsApi,
  ...agentsAdminApi,
  ...shelfDevWindowApi,
};
