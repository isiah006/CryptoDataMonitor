export interface MarketSignalResult {
    signal: "BULLISH" | "BEARISH" | "SHORT_SQUEEZE" | "LONG_SQUEEZE" | "CONFLICTING" | "NEUTRAL";
    title: string;
    explanation: string;
    score: number;
    scoreBreakdown: string[];
    sequenceDetails: string;
}

export class MarketSignalEngine {

    public static analyze(currentData: any, previousData?: any): MarketSignalResult {
        const currentPrice = currentData?.btcPrice?.price;
        const previousPrice = previousData?.btcPrice?.price;

        const currentInflow = currentData?.exchangeInflowTotal?.latestValue;
        const previousInflow = previousData?.exchangeInflowTotal?.latestValue;

        const currentOutflow = currentData?.exchangeOutflowTotal?.latestValue;
        const previousOutflow = previousData?.exchangeOutflowTotal?.latestValue;

        const currentReserve = currentData?.exchangeReserve?.latestValue;
        const previousReserve = previousData?.exchangeReserve?.latestValue;

        const currentOI = currentData?.openInterest?.latestValue;
        const previousOI = previousData?.openInterest?.latestValue;

        const currentFunding = currentData?.fundingRates?.latestValue;

        const currentLongLiq = currentData?.longLiquidations?.latestValue || 0;
        const currentShortLiq = currentData?.shortLiquidations?.latestValue || 0;

        const arkham = currentData?.arkhamIntelligence;
        const coinglass = currentData?.coinglassFlows;

        if (!currentPrice || !previousPrice) {
            return {
                signal: "NEUTRAL",
                title: "🟡 NEUTRAL (50/100)",
                score: 50,
                explanation: "Establishing baseline market data.",
                scoreBreakdown: ["Initial Baseline: 50/100"],
                sequenceDetails: "Single Snapshot Baseline"
            };
        }

        const calcChange = (prev: number, curr: number) => {
            if (!prev || prev === 0) return 0.0;
            return ((curr - prev) / prev) * 100;
        };

        const priceChange = calcChange(previousPrice, currentPrice);
        const reserveChange = calcChange(previousReserve, currentReserve);
        const oiChange = calcChange(previousOI, currentOI);
        const inflowChange = calcChange(previousInflow, currentInflow);
        const outflowChange = calcChange(previousOutflow, currentOutflow);

        let calculatedScore = 50;
        const breakdown: string[] = ["Base neutral score: 50"];

        // 1. PRICE STRUCTURE TIER (+/- 20 pts)
        if (priceChange >= 0.5) {
            calculatedScore += 20;
            breakdown.push(`Price Momentum Strong Up (+${priceChange.toFixed(2)}%): +20 pts`);
        } else if (priceChange > 0) {
            calculatedScore += 10;
            breakdown.push(`Price Momentum Up (+${priceChange.toFixed(2)}%): +10 pts`);
        } else if (priceChange <= -0.5) {
            calculatedScore -= 20;
            breakdown.push(`Price Momentum Strong Down (${priceChange.toFixed(2)}%): -20 pts`);
        } else if (priceChange < 0) {
            calculatedScore -= 10;
            breakdown.push(`Price Momentum Down (${priceChange.toFixed(2)}%): -10 pts`);
        }

        // 2. EXCHANGE RESERVE TIER (+/- 15 pts)
        if (reserveChange <= -0.01) {
            calculatedScore += 15;
            breakdown.push(`Exchange Reserve Drain / Accumulation (${reserveChange.toFixed(3)}%): +15 pts`);
        } else if (reserveChange >= 0.01) {
            calculatedScore -= 15;
            breakdown.push(`Exchange Reserve Deposit / Dumping (+${reserveChange.toFixed(3)}%): -15 pts`);
        }

        // 3. OPEN INTEREST TIER (+/- 10 pts)
        if (oiChange >= 1.5) {
            if (priceChange > 0) {
                calculatedScore += 10;
                breakdown.push(`Open Interest Expansion into Price Rise (+${oiChange.toFixed(2)}%): +10 pts`);
            } else {
                calculatedScore -= 10;
                breakdown.push(`Open Interest Expansion into Price Drop (+${oiChange.toFixed(2)}%): -10 pts`);
            }
        }

        // 4. FUNDING RATES TIER (+/- 10 pts)
        if (currentFunding < 0) {
            calculatedScore += 10;
            breakdown.push(`Funding Rate Negative (Shorts Paying Longs): +10 pts`);
        } else if (currentFunding > 0.03) {
            calculatedScore -= 10;
            breakdown.push(`Extreme Positive Funding Rate (>+0.03% Greed): -10 pts`);
        }

        // 5. LIQUIDATIONS DOMINANCE & AGGRESSION TIER (+/- 15 pts)
        const totLiq = currentLongLiq + currentShortLiq;
        if (totLiq > 0) {
            const longPct = (currentLongLiq / totLiq) * 100;
            const shortPct = (currentShortLiq / totLiq) * 100;

            if (shortPct >= 55.0) {
                if (shortPct >= 75.0) {
                    calculatedScore += 15;
                    breakdown.push(`Short Liquidations Heavy Spike (${shortPct.toFixed(1)}% Shorts Liquidated): +15 pts`);
                } else {
                    calculatedScore += 8;
                    breakdown.push(`Short Liquidations Dominant (${shortPct.toFixed(1)}% Shorts vs ${longPct.toFixed(1)}% Longs): +8 pts`);
                }
            } else if (longPct >= 55.0) {
                if (longPct >= 75.0) {
                    calculatedScore -= 15;
                    breakdown.push(`Long Liquidations Heavy Spike (${longPct.toFixed(1)}% Longs Liquidated): -15 pts`);
                } else {
                    calculatedScore -= 8;
                    breakdown.push(`Long Liquidations Dominant (${longPct.toFixed(1)}% Longs vs ${shortPct.toFixed(1)}% Shorts): -8 pts`);
                }
            } else {
                breakdown.push(`Liquidations Balanced (${longPct.toFixed(1)}% Longs | ${shortPct.toFixed(1)}% Shorts): 0 pts`);
            }
        }

        // 6. ARKHAM WHALE FLOWS TIER (+/- 10 pts)
        if (arkham?.whaleSentiment === "BULLISH_ACCUMULATION") {
            calculatedScore += 10;
            breakdown.push("Arkham Whale Sentiment: Bullish Accumulation (+10 pts)");
        } else if (arkham?.whaleSentiment === "BEARISH_DEPOSIT") {
            calculatedScore -= 10;
            breakdown.push("Arkham Whale Sentiment: Bearish Deposit (-10 pts)");
        }

        // 7. COINGLASS SPOT VS FUTURES FLOWS TIER (+/- 15 pts)
        if (coinglass?.spotFlowBias === "SPOT_ACCUMULATION") {
            calculatedScore += 15;
            breakdown.push("Coinglass Spot Flow: Spot Accumulation (+15 pts)");
        } else if (coinglass?.spotFlowBias === "SPOT_SELLING_PRESSURE") {
            calculatedScore -= 15;
            breakdown.push("Coinglass Spot Flow: Spot Selling Pressure (-15 pts)");
        }

        const finalScore = Math.max(0, Math.min(100, calculatedScore));

        if (finalScore >= 80) {
            return {
                signal: "BULLISH",
                title: `🟢 STRONG BULLISH (${finalScore}/100)`,
                explanation: `Maximum alignment across 7 tiers (${finalScore}/100 Confluence Score).`,
                score: finalScore,
                scoreBreakdown: breakdown,
                sequenceDetails: "7-Tier High Confluence Bullish Signal"
            };
        }

        if (finalScore >= 60) {
            return {
                signal: "BULLISH",
                title: `🟢 BULLISH (${finalScore}/100)`,
                explanation: `Price structure is bullish with supportive derivatives & exchange flow momentum (${finalScore}/100 Score).`,
                score: finalScore,
                scoreBreakdown: breakdown,
                sequenceDetails: "Bullish Momentum"
            };
        }

        if (finalScore <= 20) {
            return {
                signal: "BEARISH",
                title: `🔴 STRONG BEARISH (${finalScore}/100)`,
                explanation: `Maximum bearish alignment across 7 tiers (${finalScore}/100 Confluence Score).`,
                score: finalScore,
                scoreBreakdown: breakdown,
                sequenceDetails: "7-Tier High Confluence Bearish Signal"
            };
        }

        if (finalScore <= 40) {
            return {
                signal: "BEARISH",
                title: `🔴 BEARISH (${finalScore}/100)`,
                explanation: `Price structure is bearish with weak derivatives & exchange flow momentum (${finalScore}/100 Score).`,
                score: finalScore,
                scoreBreakdown: breakdown,
                sequenceDetails: "Bearish Momentum"
            };
        }

        return {
            signal: "NEUTRAL",
            title: `🟡 NEUTRAL (${finalScore}/100)`,
            explanation: `No clear 7-tier directional bias detected (${finalScore}/100 Score). Mixed market indicators.`,
            score: finalScore,
            scoreBreakdown: breakdown,
            sequenceDetails: "Neutral Market Structure"
        };
    }
}
