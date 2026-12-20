import fs from "fs-extra";
import path from "path";
import Logger from "../utils/Logger";

const STORAGE_DIR = path.join(process.cwd(), "storage");

export interface PaperPosition {
    type: "LONG" | "SHORT";
    entryPrice: number;
    positionSize: number;
    riskAmount: number;
    stopLoss: number;
    takeProfit: number;
    openedAt: string;
}

export interface TradeRecord {
    id: string;
    type: "LONG" | "SHORT";
    entryPrice: number;
    exitPrice: number;
    pnlAmount: number;
    pnlPercentage: number;
    result: "WIN" | "LOSS" | "NEUTRAL";
    reason: "TAKE_PROFIT" | "STOP_LOSS" | "SIGNAL_EXIT" | "MANUAL_CLOSE";
    timestamp: string;
}

export interface PaperWalletState {
    initialBalance: number;
    currentBalance: number;
    realizedPnl: number;
    realizedPnlPercent: number;
    winRate: number;
    totalTrades: number;
    winTrades: number;
    lossTrades: number;
    activePosition: PaperPosition | null;
    tradeHistory: TradeRecord[];
    lastUpdated: string;
}

class PaperTradingService {

    private getWalletPath(deviceId?: string): string {
        const cleanId = (deviceId || "default_device").replace(/[^a-zA-Z0-9_-]/g, "_");
        return path.join(STORAGE_DIR, `paper_wallet_${cleanId}.json`);
    }

    public async loadWallet(deviceId?: string): Promise<PaperWalletState> {
        try {
            await fs.ensureDir(STORAGE_DIR);
            const file = this.getWalletPath(deviceId);
            if (await fs.pathExists(file)) {
                return await fs.readJson(file);
            }
        } catch (_) {}

        // Default $40.00 Micro-Portfolio Starting Balance
        return {
            initialBalance: 40.00,
            currentBalance: 40.00,
            realizedPnl: 0.00,
            realizedPnlPercent: 0.00,
            winRate: 0.00,
            totalTrades: 0,
            winTrades: 0,
            lossTrades: 0,
            activePosition: null,
            tradeHistory: [],
            lastUpdated: new Date().toISOString()
        };
    }

    public async saveWallet(state: PaperWalletState, deviceId?: string): Promise<void> {
        try {
            await fs.ensureDir(STORAGE_DIR);
            const file = this.getWalletPath(deviceId);
            await fs.writeJson(file, {
                ...state,
                lastUpdated: new Date().toISOString()
            }, { spaces: 2 });
        } catch (error) {
            Logger.error(`Failed to save paper wallet for device: ${deviceId}`);
        }
    }

    public async processMarketSnapshot(snapshot: any, deviceId?: string): Promise<PaperWalletState> {
        const wallet = await this.loadWallet(deviceId);
        const btcData = snapshot?.data?.btcPrice;
        const currentPrice = btcData?.price;

        if (!currentPrice || currentPrice <= 0) {
            return wallet;
        }

        const signalTitle = String(snapshot?.signalTitle || "").toUpperCase();

        // 1. Process Active Position SL/TP & Signal Exit
        if (wallet.activePosition) {
            const pos = wallet.activePosition;
            let shouldClose = false;
            let reason: "TAKE_PROFIT" | "STOP_LOSS" | "SIGNAL_EXIT" = "SIGNAL_EXIT";

            if (pos.type === "LONG") {
                if (currentPrice >= pos.takeProfit) {
                    shouldClose = true;
                    reason = "TAKE_PROFIT";
                } else if (currentPrice <= pos.stopLoss) {
                    shouldClose = true;
                    reason = "STOP_LOSS";
                } else if (signalTitle.includes("BEARISH") || signalTitle.includes("LONG SQUEEZE") || signalTitle.includes("NEUTRAL") || signalTitle.includes("CONFLICTING")) {
                    shouldClose = true;
                    reason = "SIGNAL_EXIT";
                }
            } else if (pos.type === "SHORT") {
                if (currentPrice <= pos.takeProfit) {
                    shouldClose = true;
                    reason = "TAKE_PROFIT";
                } else if (currentPrice >= pos.stopLoss) {
                    shouldClose = true;
                    reason = "STOP_LOSS";
                } else if (signalTitle.includes("BULLISH") || signalTitle.includes("SHORT SQUEEZE") || signalTitle.includes("NEUTRAL") || signalTitle.includes("CONFLICTING")) {
                    shouldClose = true;
                    reason = "SIGNAL_EXIT";
                }
            }

            if (shouldClose) {
                const diffPct = pos.type === "LONG"
                    ? ((currentPrice - pos.entryPrice) / pos.entryPrice) * 100
                    : ((pos.entryPrice - currentPrice) / pos.entryPrice) * 100;

                const pnlAmount = Math.round((pos.positionSize * (diffPct / 100)) * 100) / 100;
                const result = pnlAmount > 0 ? "WIN" : (pnlAmount < 0 ? "LOSS" : "NEUTRAL");

                wallet.currentBalance = Math.max(1.0, Math.round((wallet.currentBalance + pnlAmount) * 100) / 100);
                wallet.realizedPnl = Math.round((wallet.currentBalance - wallet.initialBalance) * 100) / 100;
                wallet.realizedPnlPercent = Math.round(((wallet.currentBalance - wallet.initialBalance) / wallet.initialBalance) * 10000) / 100;

                wallet.totalTrades++;
                if (result === "WIN") wallet.winTrades++;
                if (result === "LOSS") wallet.lossTrades++;
                wallet.winRate = Math.round((wallet.winTrades / wallet.totalTrades) * 10000) / 100;

                const tradeRecord: TradeRecord = {
                    id: `trade_${Date.now()}`,
                    type: pos.type,
                    entryPrice: pos.entryPrice,
                    exitPrice: currentPrice,
                    pnlAmount,
                    pnlPercentage: Math.round(diffPct * 100) / 100,
                    result,
                    reason,
                    timestamp: new Date().toISOString()
                };

                wallet.tradeHistory.unshift(tradeRecord);
                if (wallet.tradeHistory.length > 20) {
                    wallet.tradeHistory = wallet.tradeHistory.slice(0, 20);
                }

                wallet.activePosition = null;
                Logger.success(`PAPER TRADE CLOSED (${pos.type}): PnL=$${pnlAmount} (${diffPct.toFixed(2)}%), Result=${result}`);
            }
        }

        // 2. Process New Position Entry (if no active position)
        if (!wallet.activePosition) {
            let entryType: "LONG" | "SHORT" | null = null;
            let slPct = 0.015; // 1.5% Stop Loss
            let tpPct = 0.035; // 3.5% Take Profit

            if (signalTitle.includes("STRONG BULLISH") || signalTitle.includes("BULLISH")) {
                entryType = "LONG";
            } else if (signalTitle.includes("SHORT SQUEEZE")) {
                entryType = "LONG";
                slPct = 0.012; // 1.2% SL
                tpPct = 0.040; // 4.0% TP
            } else if (signalTitle.includes("STRONG BEARISH") || signalTitle.includes("BEARISH")) {
                entryType = "SHORT";
            } else if (signalTitle.includes("LONG SQUEEZE")) {
                entryType = "SHORT";
                slPct = 0.012; // 1.2% SL
                tpPct = 0.040; // 4.0% TP
            }

            if (entryType) {
                const riskAmount = Math.round((wallet.currentBalance * 0.02) * 100) / 100; // 2% Risk Sizing ($0.80)
                const positionSize = Math.round(Math.min(wallet.currentBalance, 10.00) * 100) / 100; // $10.00 Position Size

                const stopLoss = entryType === "LONG"
                    ? Math.round(currentPrice * (1 - slPct) * 100) / 100
                    : Math.round(currentPrice * (1 + slPct) * 100) / 100;

                const takeProfit = entryType === "LONG"
                    ? Math.round(currentPrice * (1 + tpPct) * 100) / 100
                    : Math.round(currentPrice * (1 - tpPct) * 100) / 100;

                wallet.activePosition = {
                    type: entryType,
                    entryPrice: currentPrice,
                    positionSize,
                    riskAmount,
                    stopLoss,
                    takeProfit,
                    openedAt: new Date().toISOString()
                };

                Logger.success(`PAPER TRADE OPENED (${entryType}): Entry=$${currentPrice}, SL=$${stopLoss}, TP=$${takeProfit}`);
            }
        }

        await this.saveWallet(wallet, deviceId);
        return wallet;
    }

    public async manualClosePosition(deviceId?: string): Promise<PaperWalletState> {
        const wallet = await this.loadWallet(deviceId);
        if (wallet.activePosition) {
            const pos = wallet.activePosition;
            wallet.activePosition = null;
            await this.saveWallet(wallet, deviceId);
            Logger.warning(`Manual position close executed for device: ${deviceId}`);
        }
        return wallet;
    }

    public async resetWallet(deviceId?: string): Promise<PaperWalletState> {
        const state: PaperWalletState = {
            initialBalance: 40.00,
            currentBalance: 40.00,
            realizedPnl: 0.00,
            realizedPnlPercent: 0.00,
            winRate: 0.00,
            totalTrades: 0,
            winTrades: 0,
            lossTrades: 0,
            activePosition: null,
            tradeHistory: [],
            lastUpdated: new Date().toISOString()
        };
        await this.saveWallet(state, deviceId);
        return state;
    }
}

export default new PaperTradingService();
