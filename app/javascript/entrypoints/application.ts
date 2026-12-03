import "@/utility/Performance"; // Starts the app-wide performance timer

import $ from "jquery";
window["jQuery"] = $;
window["$"] = $;

import Rails from "@rails/ujs";
Rails.start();

// Common imports for all controllers
import "@/core/Analytics";
import "@/core/AuthOverlay";
import "@/core/common";
import "@/core/CopyButton";
import "@/core/DTextExtras";
import "@/core/DTextFormatterLoader";
import { getE621Instance } from "@/core/E621Global";
import "@/core/Navigation";
import "@/core/news_updates";
import "@/core/PaginatorFastTravel";
import "@/core/RegionNotice";
import "@/core/SavedSearchBadge";
import SettingsSync from "@/core/SettingsSync";
import "@/core/themes";
import "@/core/TOSWarning";
import "@/core/user_warning"; // Realistically, should only be on specific pages
import Logger from "@/utility/Logger";
import ToastManager from "@/utility/Toast";

Logger.log("Loading");
getE621Instance();
ToastManager.bootstrap();
SettingsSync.sync();

