import { Request, Response } from "express";
import CryptoQuantScraper from "../scrapers/CryptoQuantScraper";
import ArkhamService from "../services/ArkhamService";
import CoinglassService from "../services/CoinglassService";
import Logger from "../utils/Logger";
import PersistenceService from "../services/PersistenceService";
import PaperTradingService from "../services/PaperTradingService";
import { MarketSignalEngine } from "../logic/MarketSignalEngine";

class CryptoQuantController {

    private getDeviceId(req: Request): string {
        const headerId = req.headers["x-device-id"];
        let deviceId = "default_device";
        if (typeof headerId === "string" && headerId.trim().length > 0) {
            deviceId = headerId.trim();
        }
        PersistenceService.registerDevice(deviceId);
        return deviceId;
    }

    private handleError(
        res: Response,
        error: unknown,
        context: string
    ): void {
        console.error(`${context}:`, error);
        res.status(500).json({
            success: false,
            message: error instanceof Error ? error.message : String(error)
        });
    }

    public async getExchangeInflow(
        req: Request,
        res: Response
    ): Promise<void> {
        try {
            const result = await CryptoQuantScraper.getExchangeInflow();
            res.json(result);
        } catch (error) {
            this.handleError(res, error, "Exchange inflow fetch error");
        }
    }

    public async getExchangeOutflow(
        req: Request,
        res: Response
    ): Promise<void> {
        try {
            const result = await CryptoQuantScraper.getExchangeOutflow();
            res.json(result);
        } catch (error) {
            this.handleError(res, error, "Exchange outflow fetch error");
        }
    }

    public async getExchangeReserve(
        req: Request,
        res: Response
    ): Promise<void> {
        try {
            const result = await CryptoQuantScraper.getExchangeReserve();
            res.json(result);
        } catch (error) {
            this.handleError(res, error, "Exchange reserve fetch error");
        }
    }

    public async getOpenInterest(
        req: Request,
        res: Response
    ): Promise<void> {
        try {
            const result = await CryptoQuantScraper.getOpenInterest();
            res.json(result);
        } catch (error) {
            this.handleError(res, error, "Open interest fetch error");
        }
    }

    public async getFundingRates(
        req: Request,
        res: Response
    ): Promise<void> {
        try {
            const result = await CryptoQuantScraper.getFundingRates();
            res.json(result);
        } catch (error) {
            this.handleError(res, error, "Funding rates fetch error");
        }
    }

    public async getCachedBTCData(
        req: Request,
        res: Response
    ): Promise<void> {
        try {
            const deviceId = this.getDeviceId(req);
            const cachedData = await PersistenceService.loadCache(deviceId);
            if (cachedData) {
                res.json(cachedData);
            } else {
                res.status(404).json({
                    success: false,
                    message: `No cached data found for device: ${deviceId}`
                });
            }
        } catch (error) {
            this.handleError(res, error, "Cache retrieval error");
        }
    }

    public async executeScheduledFetch(deviceId = "default_device"): Promise<any> {
        try {
            const lastCache = await PersistenceService.loadCache(deviceId);
            const prevData = lastCache?.data || {};

            const sc = await CryptoQuantScraper.getConsolidatedBTCData();
            const arkhamData = await ArkhamService.getArkhamData(sc.netVal, sc.reserveVal);
            const coinglassData = await CoinglassService.getCoinglassFlowData(sc.netVal);

            const restoreMetric = (current: any, prevKey: string) => {
                if (current && current.success && current.latestValue !== undefined && current.latestValue !== null) {
                    return current;
                }
                const prevMetric = prevData[prevKey];
                if (prevMetric && prevMetric.success && prevMetric.latestValue !== undefined && prevMetric.latestValue !== null) {
                    return { ...prevMetric, restoredFromMemory: true };
                }
                return current || { success: false, message: "Metric unavailable" };
            };

            const restorePrice = (current: any) => {
                if (current && current.success && current.price !== undefined && current.price !== null) {
                    return current;
                }
                const prevPrice = prevData["btcPrice"];
                if (prevPrice && prevPrice.success && prevPrice.price !== undefined && prevPrice.price !== null) {
                    return { ...prevPrice, restoredFromMemory: true };
                }
                return current || { success: false, message: "Price unavailable" };
            };

            const responseData = {
                success: true,
                asset: "BTC",
                deviceId,
                VERSION: "V3_CONSOLIDATED_ZERO_NA",
                timestamp: new Date().toISOString(),
                data: {
                    btcPrice: restorePrice(sc.btcPrice),
                    exchangeInflowTotal: restoreMetric(sc.exchangeInflowTotal, "exchangeInflowTotal"),
                    exchangeOutflowTotal: restoreMetric(sc.exchangeOutflowTotal, "exchangeOutflowTotal"),
                    exchangeReserve: restoreMetric(sc.exchangeReserve, "exchangeReserve"),
                    openInterest: restoreMetric(sc.openInterest, "openInterest"),
                    fundingRates: restoreMetric(sc.fundingRates, "fundingRates"),
                    longLiquidations: restoreMetric(sc.longLiquidations, "longLiquidations"),
                    shortLiquidations: restoreMetric(sc.shortLiquidations, "shortLiquidations"),
                    arkhamIntelligence: arkhamData || prevData["arkhamIntelligence"],
                    coinglassFlows: coinglassData || prevData["coinglassFlows"]
                }
            };

            // Evaluate Quant Confluence Market Signal
            const signalAnalysis = MarketSignalEngine.analyze(responseData.data, prevData);
            const enrichedSnapshot = {
                ...responseData,
                signalTitle: signalAnalysis.title,
                signalType: signalAnalysis.signal,
                quantScore: signalAnalysis.score,
                signalExplanation: signalAnalysis.explanation,
                scoreBreakdown: signalAnalysis.scoreBreakdown
            };

            // Process Paper Trading State
            const paperWallet = await PaperTradingService.processMarketSnapshot(enrichedSnapshot, deviceId);
            const finalPayload = {
                ...enrichedSnapshot,
                paperWallet
            };

            await PersistenceService.saveCache(finalPayload, deviceId);
            Logger.info(`Scheduled Market Fetch & Paper Trading processed for Device: ${deviceId} (${signalAnalysis.title})`);
            return finalPayload;
        } catch (error) {
            Logger.warning(`Scheduled fetch error: ${String(error)}`);
            return null;
        }
    }

    public async getBTCData(
        req: Request,
        res: Response
    ): Promise<void> {
        const deviceId = this.getDeviceId(req);
        console.log(`🔥🔥🔥 getBTCData CONTROLLER HIT FOR DEVICE: ${deviceId} 🔥🔥🔥`);

        try {
            const finalPayload = await this.executeScheduledFetch(deviceId);
            if (finalPayload) {
                res.json(finalPayload);
                return;
            }
            throw new Error("Failed to process market snapshot");
        } catch (error) {
            Logger.warning(`Live fetch degraded for device ${deviceId}: ${String(error)}. Serving cached fallback...`);

            const cachedData = await PersistenceService.loadCache(deviceId);
            if (cachedData) {
                const paperWallet = await PaperTradingService.loadWallet(deviceId);
                res.json({
                    ...cachedData,
                    paperWallet,
                    cachedFallback: true,
                    message: "Live fetch degraded. Serving cached market snapshot."
                });
                return;
            }

            this.handleError(
                res,
                error,
                "CryptoQuant BTC fetch error"
            );
        }
    }

    public async getPaperWallet(
        req: Request,
        res: Response
    ): Promise<void> {
        try {
            const deviceId = this.getDeviceId(req);
            const wallet = await PaperTradingService.loadWallet(deviceId);
            res.json({ success: true, paperWallet: wallet });
        } catch (error) {
            this.handleError(res, error, "Paper wallet loading error");
        }
    }

    public async manualClosePaperPosition(
        req: Request,
        res: Response
    ): Promise<void> {
        try {
            const deviceId = this.getDeviceId(req);
            const wallet = await PaperTradingService.manualClosePosition(deviceId);
            res.json({ success: true, paperWallet: wallet, message: "Active position closed manually." });
        } catch (error) {
            this.handleError(res, error, "Manual position close error");
        }
    }

    public async resetPaperWallet(
        req: Request,
        res: Response
    ): Promise<void> {
        try {
            const deviceId = this.getDeviceId(req);
            const wallet = await PaperTradingService.resetWallet(deviceId);
            res.json({ success: true, paperWallet: wallet, message: "Paper wallet reset to $40.00 USDT." });
        } catch (error) {
            this.handleError(res, error, "Paper wallet reset error");
        }
    }

    /**
     * Wipe storage for this specific device
     */
    public async clearBTCData(
        req: Request,
        res: Response
    ): Promise<void> {
        const deviceId = this.getDeviceId(req);
        await PersistenceService.clearCache(deviceId);
        res.json({ success: true, message: `Storage wiped for device: ${deviceId}` });
    }

}

export default new CryptoQuantController();
