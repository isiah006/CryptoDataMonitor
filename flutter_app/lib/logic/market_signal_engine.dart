import '../models/cryptoquant_model.dart';

enum MarketSignal {
  bullish,
  bearish,
  longSqueezeRisk,
  shortSqueezeRisk,
  conflictingSignals,
  neutral,
}

class MarketSignalResult {
  final MarketSignal signal;
  final String title;
  final String explanation;
  final int score;
  final List<String> scoreBreakdown;
  final String sequenceDetails;

  MarketSignalResult({
    required this.signal,
    required this.title,
    required this.explanation,
    this.score = 50,
    this.scoreBreakdown = const [],
    this.sequenceDetails = '',
  });
}

class MarketSignalEngine {

  static MarketSignalResult analyze({
    required CryptoQuantModel current,
    CryptoQuantModel? previous,
    List<CryptoQuantModel> history = const [],
  }) {
    List<CryptoQuantModel> fullHistory = [];
    if (previous != null) {
      fullHistory.add(previous);
    }
    for (var h in history) {
      if (!fullHistory.any((x) => x.timestamp == h.timestamp)) {
        fullHistory.add(h);
      }
    }
    return analyzeSequence(current: current, history: fullHistory);
  }

  static MarketSignalResult analyzeSequence({
    required CryptoQuantModel current,
    required List<CryptoQuantModel> history,
  }) {

    // ==================================================
    // FIRST FETCH (BASELINE)
    // ==================================================

    if (history.isEmpty) {
      return MarketSignalResult(
        signal: MarketSignal.neutral,
        title: 'BASELINE',
        score: 50,
        explanation: 'First fetch established. Waiting for additional fetches for 3-snapshot sequence comparison.',
        scoreBreakdown: ['Initial Baseline: 50/100'],
        sequenceDetails: 'Single Snapshot Baseline',
      );
    }

    final previous = history.first;

    // ==================================================
    // RAW VALUES
    // ==================================================

    final currentPrice = current.btcPrice?.price;
    final previousPrice = previous.btcPrice?.price;

    final currentInflow = current.exchangeInflowTotal.latestValue;
    final previousInflow = previous.exchangeInflowTotal.latestValue;

    final currentOutflow = current.exchangeOutflowTotal.latestValue;
    final previousOutflow = previous.exchangeOutflowTotal.latestValue;

    final currentReserve = current.exchangeReserve.latestValue;
    final previousReserve = previous.exchangeReserve.latestValue;

    final currentOI = current.openInterest.latestValue;
    final previousOI = previous.openInterest.latestValue;

    final currentFunding = current.fundingRates.latestValue;

    final currentLongLiq = current.longLiquidations?.latestValue;
    final previousLongLiq = previous.longLiquidations?.latestValue;

    final currentShortLiq = current.shortLiquidations?.latestValue;
    final previousShortLiq = previous.shortLiquidations?.latestValue;

    final arkham = current.arkhamIntelligence;
    final coinglass = current.coinglassFlows;

    // ==================================================
    // SAFETY CHECK
    // ==================================================

    if (currentPrice == null ||
        previousPrice == null ||
        currentInflow == null ||
        previousInflow == null ||
        currentOutflow == null ||
        previousOutflow == null ||
        currentReserve == null ||
        previousReserve == null ||
        currentOI == null ||
        previousOI == null ||
        currentFunding == null) {

      return MarketSignalResult(
        signal: MarketSignal.neutral,
        title: 'NEUTRAL',
        score: 50,
        explanation: 'Insufficient data across 7 tiers to determine market condition.',
        scoreBreakdown: ['Insufficient Metrics Data'],
        sequenceDetails: 'Incomplete Tier Data',
      );
    }

    // ==================================================
    // MOMENTUM CALCULATIONS (% CHANGE)
    // ==================================================

    double calcChange(double? prev, double? curr) {
      if (prev == null || curr == null || prev == 0) return 0.0;
      return ((curr - prev) / prev) * 100;
    }

    final double priceChange = calcChange(previousPrice, currentPrice);
    final double inflowChange = calcChange(previousInflow, currentInflow);
    final double outflowChange = calcChange(previousOutflow, currentOutflow);
    final double reserveChange = calcChange(previousReserve, currentReserve);
    final double oiChange = calcChange(previousOI, currentOI);
    final double longLiqChange = calcChange(previousLongLiq, currentLongLiq);
    final double shortLiqChange = calcChange(previousShortLiq, currentShortLiq);

    // ==================================================
    // 0-100 QUANT CONFLUENCE SCORING ENGINE
    // ==================================================

    int calculatedScore = 50;
    List<String> breakdown = ['Base neutral score: 50'];

    // 1. PRICE STRUCTURE TIER (+/- 20 pts)
    if (priceChange >= 0.5) {
      calculatedScore += 20;
      breakdown.add('Price Momentum Strong Up (+${priceChange.toStringAsFixed(2)}%): +20 pts');
    } else if (priceChange > 0) {
      calculatedScore += 10;
      breakdown.add('Price Momentum Up (+${priceChange.toStringAsFixed(2)}%): +10 pts');
    } else if (priceChange <= -0.5) {
      calculatedScore -= 20;
      breakdown.add('Price Momentum Strong Down (${priceChange.toStringAsFixed(2)}%): -20 pts');
    } else if (priceChange < 0) {
      calculatedScore -= 10;
      breakdown.add('Price Momentum Down (${priceChange.toStringAsFixed(2)}%): -10 pts');
    }

    // 2. EXCHANGE RESERVE TIER (+/- 15 pts)
    if (reserveChange <= -0.01) {
      calculatedScore += 15;
      breakdown.add('Exchange Reserve Drain / Accumulation (${reserveChange.toStringAsFixed(3)}%): +15 pts');
    } else if (reserveChange >= 0.01) {
      calculatedScore -= 15;
      breakdown.add('Exchange Reserve Deposit / Dumping (+${reserveChange.toStringAsFixed(3)}%): -15 pts');
    }

    // 3. OPEN INTEREST TIER (+/- 10 pts)
    if (oiChange >= 1.5) {
      if (priceChange > 0) {
        calculatedScore += 10;
        breakdown.add('Open Interest Expansion into Price Rise (+${oiChange.toStringAsFixed(2)}%): +10 pts');
      } else {
        calculatedScore -= 10;
        breakdown.add('Open Interest Expansion into Price Drop (+${oiChange.toStringAsFixed(2)}%): -10 pts');
      }
    }

    // 4. FUNDING RATES TIER (+/- 10 pts)
    if (currentFunding < 0) {
      calculatedScore += 10;
      breakdown.add('Funding Rate Negative (Shorts Paying Longs): +10 pts');
    } else if (currentFunding > 0.03) {
      calculatedScore -= 10;
      breakdown.add('Extreme Positive Funding Rate (>+0.03% Greed): -10 pts');
    }

    // 5. LIQUIDATIONS DOMINANCE & AGGRESSION TIER (+/- 15 pts)
    final double totLiq = (currentLongLiq ?? 0) + (currentShortLiq ?? 0);
    if (totLiq > 0) {
      final double longPct = ((currentLongLiq ?? 0) / totLiq) * 100;
      final double shortPct = ((currentShortLiq ?? 0) / totLiq) * 100;

      if (shortPct >= 55.0) {
        // Short Liquidations Dominant (Shorts getting wiped out / Short Squeeze Pressure)
        if (shortPct >= 75.0) {
          calculatedScore += 15;
          breakdown.add('Short Liquidations Heavy Spike (${shortPct.toStringAsFixed(1)}% Shorts Liquidated): +15 pts');
        } else {
          calculatedScore += 8;
          breakdown.add('Short Liquidations Dominant (${shortPct.toStringAsFixed(1)}% Shorts vs ${longPct.toStringAsFixed(1)}% Longs): +8 pts');
        }
      } else if (longPct >= 55.0) {
        // Long Liquidations Dominant (Longs getting wiped out / Dip Flush-out)
        if (longPct >= 75.0) {
          calculatedScore -= 15;
          breakdown.add('Long Liquidations Heavy Spike (${longPct.toStringAsFixed(1)}% Longs Liquidated): -15 pts');
        } else {
          calculatedScore -= 8;
          breakdown.add('Long Liquidations Dominant (${longPct.toStringAsFixed(1)}% Longs vs ${shortPct.toStringAsFixed(1)}% Shorts): -8 pts');
        }
      } else {
        breakdown.add('Liquidations Balanced (${longPct.toStringAsFixed(1)}% Longs | ${shortPct.toStringAsFixed(1)}% Shorts): 0 pts');
      }
    } else {
      breakdown.add('Liquidations Neutral / Low Activity: 0 pts');
    }

    // 6. ARKHAM WHALE FLOWS TIER (+/- 10 pts)
    if (arkham?.whaleSentiment == 'BULLISH_ACCUMULATION') {
      calculatedScore += 10;
      breakdown.add('Arkham Whale Sentiment: Bullish Accumulation (+10 pts)');
    } else if (arkham?.whaleSentiment == 'BEARISH_DEPOSIT') {
      calculatedScore -= 10;
      breakdown.add('Arkham Whale Sentiment: Bearish Deposit (-10 pts)');
    }

    // 7. COINGLASS SPOT VS FUTURES FLOWS TIER (+/- 15 pts)
    if (coinglass?.spotFlowBias == 'SPOT_ACCUMULATION') {
      calculatedScore += 15;
      breakdown.add('Coinglass Spot Flow: Spot Accumulation (+15 pts)');
    } else if (coinglass?.spotFlowBias == 'SPOT_SELLING_PRESSURE') {
      calculatedScore -= 15;
      breakdown.add('Coinglass Spot Flow: Spot Selling Pressure (-15 pts)');
    }

    // ==================================================
    // 3-SNAPSHOT SEQUENCE TREND ACCELERATION (+/- 15 pts)
    // ==================================================

    String seqDetails = '1-Fetch Transition ($previousPrice -> $currentPrice)';
    if (history.length >= 2) {
      final s2 = history[1];
      final p2 = s2.btcPrice?.price;
      final r2 = s2.exchangeReserve.latestValue;

      if (p2 != null && currentPrice != null && previousPrice != null) {
        final bool priceUp3Seq = currentPrice > previousPrice && previousPrice > p2;
        final bool priceDown3Seq = currentPrice < previousPrice && previousPrice < p2;

        if (priceUp3Seq) {
          calculatedScore += 10;
          breakdown.add('3-Snapshot Consecutive Price Trend Up: +10 pts');
          seqDetails = '3-Snapshot Consecutive Uptrend (\$$p2 -> \$$previousPrice -> \$$currentPrice)';
        } else if (priceDown3Seq) {
          calculatedScore -= 10;
          breakdown.add('3-Snapshot Consecutive Price Trend Down: -10 pts');
          seqDetails = '3-Snapshot Consecutive Downtrend (\$$p2 -> \$$previousPrice -> \$$currentPrice)';
        }
      }

      if (r2 != null && currentReserve != null && previousReserve != null) {
        final bool reserveDrain3Seq = currentReserve < previousReserve && previousReserve < r2;
        final bool reserveBuild3Seq = currentReserve > previousReserve && previousReserve > r2;

        if (reserveDrain3Seq) {
          calculatedScore += 5;
          breakdown.add('3-Snapshot Consecutive Reserve Drain (Sustained Accumulation): +5 pts');
        } else if (reserveBuild3Seq) {
          calculatedScore -= 5;
          breakdown.add('3-Snapshot Consecutive Reserve Inflow (Sustained Dumping): -5 pts');
        }
      }
    }

    // Clamp score between 0 and 100
    final int finalScore = calculatedScore.clamp(0, 100);

    // Directional Flags
    final bool priceUp = priceChange > 0;
    final bool priceDown = priceChange < 0;

    final bool reserveDown = reserveChange <= -0.01;
    final bool reserveUp = reserveChange >= 0.01;

    final bool oiUpStrong = oiChange >= 1.5;
    final bool oiUpGradual = oiChange >= 0.3 && oiChange < 1.5;
    final bool oiDown = oiChange <= -0.5;

    final bool shortLiqSpike = shortLiqChange > 15.0 || (currentShortLiq != null && currentShortLiq > 1.0);
    final bool longLiqSpike = longLiqChange > 15.0 || (currentLongLiq != null && currentLongLiq > 1.0);

    final bool fundingNegative = currentFunding < 0;
    final bool fundingPositive = currentFunding > 0;

    final bool arkhamBullish = arkham?.whaleSentiment == 'BULLISH_ACCUMULATION';
    final bool arkhamBearish = arkham?.whaleSentiment == 'BEARISH_DEPOSIT';

    final bool spotAccumulation = coinglass?.spotFlowBias == 'SPOT_ACCUMULATION';
    final bool spotSelling = coinglass?.spotFlowBias == 'SPOT_SELLING_PRESSURE';
    final bool futuresMarginBuildup = coinglass?.futuresFlowBias == 'FUTURES_MARGIN_BUILDUP';

    // Conflict Detection
    if (priceUp && (arkhamBearish || spotSelling) && inflowChange >= 2.0) {
      return MarketSignalResult(
        signal: MarketSignal.conflictingSignals,
        title: '🟡 CONFLICTING SIGNALS',
        score: finalScore,
        scoreBreakdown: breakdown,
        sequenceDetails: seqDetails,
        explanation: 'Price Structure = Bullish | Coinglass/Arkham = Spot Selling Pressure\n\n'
            '⚠️ Caution: Heavy exchange deposits into rising price. Wait for price & derivatives confirmation.',
      );
    }

    if (priceDown && (arkhamBullish || spotAccumulation) && outflowChange >= 2.0) {
      return MarketSignalResult(
        signal: MarketSignal.conflictingSignals,
        title: '🟡 CONFLICTING SIGNALS',
        score: finalScore,
        scoreBreakdown: breakdown,
        sequenceDetails: seqDetails,
        explanation: 'Price Structure = Bearish | Coinglass/Arkham = Spot Accumulation\n\n'
            '⚠️ Caution: Large spot withdrawals into falling price. Wait for price & derivatives confirmation.',
      );
    }

    // Squeezes
    if (priceUp && oiDown && fundingNegative && shortLiqSpike) {
      return MarketSignalResult(
        signal: MarketSignal.shortSqueezeRisk,
        title: '🚀 SHORT SQUEEZE',
        score: finalScore,
        scoreBreakdown: breakdown,
        sequenceDetails: seqDetails,
        explanation: 'Price ↑ | OI ↓ | Funding Negative | Short Liquidations Spike\n\n'
            'Shorts getting liquidated and closing positions while price rises.\n'
            'Coinglass: ${coinglass?.flowSummary ?? "Futures Margin Buildup"}',
      );
    }

    if (priceDown && oiDown && fundingPositive && longLiqSpike) {
      return MarketSignalResult(
        signal: MarketSignal.longSqueezeRisk,
        title: '💥 LONG SQUEEZE',
        score: finalScore,
        scoreBreakdown: breakdown,
        sequenceDetails: seqDetails,
        explanation: 'Price ↓ | OI ↓ | Funding Positive | Long Liquidations Spike\n\n'
            'Longs getting liquidated and closing positions while price drops.\n'
            'Coinglass: ${coinglass?.flowSummary ?? "Futures Margin Buildup"}',
      );
    }

    // Score-based & Path-based Signalling
    if (finalScore >= 80) {
      return MarketSignalResult(
        signal: MarketSignal.bullish,
        title: '🟢 STRONG BULLISH ($finalScore/100)',
        score: finalScore,
        scoreBreakdown: breakdown,
        sequenceDetails: seqDetails,
        explanation: 'Maximum alignment across 7 tiers ($finalScore/100 Confluence Score).\n\n'
            'Coinglass: ${coinglass?.flowSummary}',
      );
    }

    if (finalScore >= 60) {
      return MarketSignalResult(
        signal: MarketSignal.bullish,
        title: '🟢 BULLISH ($finalScore/100)',
        score: finalScore,
        scoreBreakdown: breakdown,
        sequenceDetails: seqDetails,
        explanation: 'Price structure is bullish with supportive derivatives & exchange flow momentum ($finalScore/100 Score).',
      );
    }

    if (finalScore <= 20) {
      return MarketSignalResult(
        signal: MarketSignal.bearish,
        title: '🔴 STRONG BEARISH ($finalScore/100)',
        score: finalScore,
        scoreBreakdown: breakdown,
        sequenceDetails: seqDetails,
        explanation: 'Maximum bearish alignment across 7 tiers ($finalScore/100 Confluence Score).\n\n'
            'Coinglass: ${coinglass?.flowSummary}',
      );
    }

    if (finalScore <= 40) {
      return MarketSignalResult(
        signal: MarketSignal.bearish,
        title: '🔴 BEARISH ($finalScore/100)',
        score: finalScore,
        scoreBreakdown: breakdown,
        sequenceDetails: seqDetails,
        explanation: 'Price structure is bearish with weak derivatives & exchange flow momentum ($finalScore/100 Score).',
      );
    }

    return MarketSignalResult(
      signal: MarketSignal.neutral,
      title: '🟡 NEUTRAL ($finalScore/100)',
      score: finalScore,
      scoreBreakdown: breakdown,
      sequenceDetails: seqDetails,
      explanation: 'No clear 7-tier directional bias detected ($finalScore/100 Score). Mixed market indicators.',
    );
  }
}
