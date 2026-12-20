import CryptoQuantController from "../controllers/CryptoQuantController";
import Logger from "../utils/Logger";

// 4 Hours interval in milliseconds (4 * 60 * 60 * 1000)
const FOUR_HOURS_MS = 4 * 60 * 60 * 1000;

class AutoSchedulerService {
    private timer: NodeJS.Timeout | null = null;
    private isRunning: boolean = false;

    public start(): void {
        if (this.isRunning) return;
        this.isRunning = true;

        Logger.info("🤖 Starting Autonomous AI 4-Hour Auto-Scheduler...");

        // Initial run on boot after 10 seconds
        setTimeout(() => {
            this.executeAutoTask();
        }, 10000);

        // Schedule every 4 hours
        this.timer = setInterval(() => {
            this.executeAutoTask();
        }, FOUR_HOURS_MS);
    }

    private async executeAutoTask(): Promise<void> {
        try {
            Logger.info("🤖 [4-HOUR SCHEDULER] Auto-Fetching live market snapshot & processing paper trades...");
            await CryptoQuantController.executeScheduledFetch("default_device");
            Logger.success("🤖 [4-HOUR SCHEDULER] Completed 4-hour background cycle successfully.");
        } catch (error) {
            Logger.warning(`🤖 [4-HOUR SCHEDULER] Task error: ${String(error)}`);
        }
    }

    public stop(): void {
        if (this.timer) {
            clearInterval(this.timer);
            this.timer = null;
        }
        this.isRunning = false;
        Logger.warning("🤖 Autonomous AI Auto-Scheduler stopped.");
    }
}

export default new AutoSchedulerService();
