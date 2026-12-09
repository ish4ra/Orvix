import { overview } from "./overview.js";
import { live } from "./live.js";
import { installations } from "./installations.js";
import { audience } from "./audience.js";
import { versions } from "./versions.js";
import { usage } from "./usage.js";
import { reliability } from "./reliability.js";
import { accounts } from "./accounts.js";
import { releases } from "./releases.js";
import { health } from "./health.js";

/// Navigation order.
export const VIEWS = [overview, live, installations, audience, versions, usage, reliability, accounts, releases, health];
export const VIEW_BY_ID = Object.fromEntries(VIEWS.map((v) => [v.id, v]));
