import CryptoQuantController from "../controllers/CryptoQuantController";
import PersistenceService from "./PersistenceService";
import Logger from "../utils/Logger";

// 4 Hours interval in milliseconds (4 * 60 * 60 * 1000)
const FOUR_HOURS_MS = 4 * 60 * 60 * 1000;
// 10 Minutes interval for Render Keep-Alive ping (10 * 60 * 1000)
const TEN_MINUTES_MS = 10 * 60 * 1000;

class AutoSchedulerService {
    private timer: NodeJS.Timeout | null = null;
    private keepAliveTimer: NodeJS.Timeout | null = null;
    private isRunning: boolean = false;

    public start(): void {
        if (this.isRunning) return;
        this.isRunning = true;

        Logger.info("🤖 Starting Autonomous AI 4-Hour Auto-Scheduler & 24/7 Keep-Alive Engine...");

        // Initial run on boot after 10 seconds
        setTimeout(() => {
            this.executeAutoTask();
        }, 10000);

        // Schedule 4-hour background fetch & auto-trade cycle
        this.timer = setInterval(() => {
            this.executeAutoTask();
        }, FOUR_HOURS_MS);

        // Schedule 10-minute Render Keep-Alive self-ping to prevent server sleep
        this.keepAliveTimer = setInterval(() => {
            this.executeKeepAlivePing();
        }, TEN_MINUTES_MS);
    }

    private async executeKeepAlivePing(): Promise<void> {
        try {
            const renderUrl = process.env.RENDER_EXTERNAL_URL || "https://cryptodatamonitor-backend.onrender.com";
            const pingUrl = `${renderUrl}/health`;
            const res = await fetch(pingUrl, {
                headers: { "User-Agent": "CryptDM-KeepAlive/1.0" }
            });
            if (res.ok) {
                Logger.info(`⚡ [KEEP-ALIVE] 24/7 Self-ping success to ${pingUrl} (Status: ${res.status})`);
            }
        } catch (error) {
            Logger.warning(`⚡ [KEEP-ALIVE] Self-ping warning: ${String(error)}`);
        }
    }

    private async executeAutoTask(): Promise<void> {
        try {
            Logger.info("🤖 [4-HOUR SCHEDULER] Auto-Fetching live market snapshot & processing paper trades...");
            const devices = await PersistenceService.getRegisteredDevices();
            for (const deviceId of devices) {
                await CryptoQuantController.executeScheduledFetch(deviceId);
            }
            Logger.success(`🤖 [4-HOUR SCHEDULER] Completed 4-hour background cycle for ${devices.length} active device(s).`);
        } catch (error) {
            Logger.warning(`🤖 [4-HOUR SCHEDULER] Task error: ${String(error)}`);
        }
    }

    public stop(): void {
        if (this.timer) {
            clearInterval(this.timer);
            this.timer = null;
        }
        if (this.keepAliveTimer) {
            clearInterval(this.keepAliveTimer);
            this.keepAliveTimer = null;
        }
        this.isRunning = false;
        Logger.warning("🤖 Autonomous AI Auto-Scheduler stopped.");
    }
}

export default new AutoSchedulerService();
