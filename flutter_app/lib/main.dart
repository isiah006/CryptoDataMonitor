import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'services/cryptoquant_api_service.dart';
import 'models/cryptoquant_model.dart';
import 'logic/market_signal_engine.dart';
import 'widgets/btc_price_chart.dart';

final ValueNotifier<ThemeMode> themeNotifier = ValueNotifier(ThemeMode.dark);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final prefs = await SharedPreferences.getInstance();
    final isDark = prefs.getBool('is_dark_mode') ?? true;
    themeNotifier.value = isDark ? ThemeMode.dark : ThemeMode.light;
  } catch (_) {}
  runApp(const CryptoDataMonitorApp());
}

class CryptoDataMonitorApp extends StatelessWidget {
  const CryptoDataMonitorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeNotifier,
      builder: (_, ThemeMode currentMode, __) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'CryptDM',
          themeMode: currentMode,
          theme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.light,
            colorSchemeSeed: Colors.blue,
            scaffoldBackgroundColor: const Color(0xFFF8F9FA),
            cardTheme: CardThemeData(
              elevation: 1,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          darkTheme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.dark,
            colorSchemeSeed: Colors.blue,
            scaffoldBackgroundColor: const Color(0xFF121212),
            cardTheme: CardThemeData(
              color: const Color(0xFF1E1E1E),
              elevation: 2,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          home: const CryptoQuantDashboard(),
        );
      },
    );
  }
}

class CryptoQuantDashboard extends StatefulWidget {
  const CryptoQuantDashboard({super.key});

  @override
  State<CryptoQuantDashboard> createState() => _CryptoQuantDashboardState();
}

class _CryptoQuantDashboardState extends State<CryptoQuantDashboard> {
  CryptoQuantModel? previousSnapshot;
  CryptoQuantModel? currentSnapshot;
  List<CryptoQuantModel> snapshotHistory = [];
  MarketSignalResult? signalResult;

  bool _isInitialized = false;
  bool _isLoading = false;
  String? _error;
  Timer? _autoSyncTimer;

  @override
  void initState() {
    super.initState();
    _initApp();
  }

  @override
  void dispose() {
    _autoSyncTimer?.cancel();
    super.dispose();
  }

  Future<void> _initApp() async {
    await CryptoQuantApiService.loadCustomBaseUrl();
    await _loadLocalData();
    _startAutoSyncTimer();

    if (mounted) {
      setState(() {
        _isInitialized = true;
      });
    }
  }

  void _startAutoSyncTimer() {
    _autoSyncTimer?.cancel();
    _autoSyncTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      await _autoSyncPoll();
    });
  }

  Future<void> _autoSyncPoll() async {
    if (_isLoading) return;
    try {
      final cached = await CryptoQuantApiService.getCachedBTCData();
      if (cached != null && mounted) {
        if (currentSnapshot == null || cached.timestamp != currentSnapshot!.timestamp || cached.paperWallet != currentSnapshot!.paperWallet) {
          final newSignal = MarketSignalEngine.analyze(
            current: cached,
            previous: previousSnapshot,
            history: snapshotHistory,
          );
          setState(() {
            if (currentSnapshot != null && cached.timestamp != currentSnapshot!.timestamp) {
              previousSnapshot = currentSnapshot;
            }
            currentSnapshot = cached;
            signalResult = newSignal;
          });
          await _saveToLocal();
        }
      }
    } catch (_) {}
  }

  Future<void> _toggleTheme() async {
    final newMode = themeNotifier.value == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    themeNotifier.value = newMode;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('is_dark_mode', newMode == ThemeMode.dark);
    } catch (_) {}
  }

  Future<void> _loadLocalData() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final currentJson = prefs.getString('current_snapshot');
      final previousJson = prefs.getString('previous_snapshot');
      final historyListJson = prefs.getStringList('snapshot_history_list') ?? [];

      List<CryptoQuantModel> historyList = [];
      for (var str in historyListJson) {
        try {
          historyList.add(CryptoQuantModel.fromJson(jsonDecode(str)));
        } catch (_) {}
      }

      if (currentJson != null) {
        final currentData = CryptoQuantModel.fromJson(jsonDecode(currentJson));
        CryptoQuantModel? previousData;
        if (previousJson != null) {
          previousData = CryptoQuantModel.fromJson(jsonDecode(previousJson));
        }

        final signal = MarketSignalEngine.analyze(
          current: currentData,
          previous: previousData,
          history: historyList,
        );

        if (mounted) {
          setState(() {
            currentSnapshot = currentData;
            previousSnapshot = previousData;
            snapshotHistory = historyList;
            signalResult = signal;
          });
        }
      }
    } catch (e) {
      debugPrint('Local load error: $e');
    }
  }

  Future<void> _saveToLocal() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (currentSnapshot != null) {
        await prefs.setString('current_snapshot', jsonEncode(currentSnapshot!.toJson()));
      }
      if (previousSnapshot != null) {
        await prefs.setString('previous_snapshot', jsonEncode(previousSnapshot!.toJson()));
      }

      List<CryptoQuantModel> historyList = List.from(snapshotHistory);
      if (currentSnapshot != null) {
        if (!historyList.any((x) => x.timestamp == currentSnapshot!.timestamp)) {
          historyList.insert(0, currentSnapshot!);
        }
      }
      if (historyList.length > 5) {
        historyList = historyList.sublist(0, 5);
      }
      final historyJsonStrings = historyList.map((x) => jsonEncode(x.toJson())).toList();
      await prefs.setStringList('snapshot_history_list', historyJsonStrings);
    } catch (e) {
      debugPrint('Save error: $e');
    }
  }

  Future<void> _clearAll() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
      await CryptoQuantApiService.clearBackendStorage();
      if (mounted) {
        setState(() {
          currentSnapshot = null;
          previousSnapshot = null;
          snapshotHistory = [];
          signalResult = null;
          _error = null;
        });
      }
    } catch (_) {}
  }

  Future<void> fetchBTCData() async {
    if (_isLoading) return;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      if (currentSnapshot != null) {
        snapshotHistory.removeWhere((x) => x.timestamp == currentSnapshot!.timestamp);
        snapshotHistory.insert(0, currentSnapshot!);
        if (snapshotHistory.length > 5) {
          snapshotHistory = snapshotHistory.sublist(0, 5);
        }
      }

      final newData = await CryptoQuantApiService.getBTCData();
      final newSignal = MarketSignalEngine.analyze(
        current: newData,
        previous: currentSnapshot,
        history: snapshotHistory,
      );

      if (mounted) {
        setState(() {
          previousSnapshot = currentSnapshot;
          currentSnapshot = newData;
          signalResult = newSignal;
        });
        await _saveToLocal();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Widget _buildSettingsDialog() {
    final urlController = TextEditingController(text: CryptoQuantApiService.baseUrl);
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.tune),
          SizedBox(width: 8),
          Text('Server Settings'),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Enter your Render.com Backend URL:'),
          const SizedBox(height: 8),
          TextField(
            controller: urlController,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              labelText: 'Server Base URL',
              hintText: 'https://cryptodatamonitor-backend.onrender.com',
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Default: ${CryptoQuantApiService.defaultBaseUrl}',
            style: const TextStyle(fontSize: 11, color: Colors.grey),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await CryptoQuantApiService.setCustomBaseUrl('');
            if (mounted) {
              Navigator.pop(context);
              fetchBTCData();
            }
          },
          child: const Text('RESET TO DEFAULT'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          onPressed: () async {
            await CryptoQuantApiService.setCustomBaseUrl(urlController.text);
            if (mounted) {
              Navigator.pop(context);
              fetchBTCData();
            }
          },
          child: const Text('SAVE & CONNECT'),
        ),
      ],
    );
  }

  void _openSettings() {
    showDialog(
      context: context,
      builder: (_) => _buildSettingsDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('CryptDM', style: TextStyle(fontWeight: FontWeight.bold)),
        centerTitle: true,
        actions: [
          ValueListenableBuilder<ThemeMode>(
            valueListenable: themeNotifier,
            builder: (_, mode, __) {
              final isDark = mode == ThemeMode.dark;
              return IconButton(
                icon: Icon(isDark ? Icons.wb_sunny_outlined : Icons.nightlight_round),
                onPressed: _toggleTheme,
                tooltip: isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openSettings,
            tooltip: 'Server Settings',
          ),
        ],
      ),
      body: !_isInitialized
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: fetchBTCData,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _buildHeaderActions(),
                  const SizedBox(height: 16),
                  const BtcPriceChart(),
                  const SizedBox(height: 20),
                  if (_error != null) _buildErrorCard(),
                  if (currentSnapshot == null && !_isLoading && _error == null) _buildEmptyState(),
                  if (currentSnapshot != null) _buildDashboard(),
                  const SizedBox(height: 40),
                ],
              ),
            ),
    );
  }

  Widget _buildHeaderActions() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: ElevatedButton.icon(
            onPressed: _isLoading ? null : fetchBTCData,
            icon: _isLoading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
            label: Text(_isLoading ? 'FETCHING...' : 'FETCH BTC DATA'),
            style: ElevatedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
        ),
        const SizedBox(width: 12),
        OutlinedButton.icon(
          onPressed: _isLoading ? null : _clearAll,
          icon: const Icon(Icons.delete_outline, size: 18),
          label: const Text('CLEAR'),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
          ),
        ),
      ],
    );
  }

  Widget _buildErrorCard() {
    return Card(
      color: Colors.red.withOpacity(0.1),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            const Icon(Icons.error_outline, color: Colors.red),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _error!,
                style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(32),
        child: Column(
          children: [
            Icon(Icons.analytics_outlined, size: 64, color: Colors.grey),
            SizedBox(height: 16),
            Text(
              'No Market Data Loaded',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            SizedBox(height: 8),
            Text(
              'Tap "FETCH BTC DATA" to connect to backend and analyze market signals.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  String _formatTimestamp(String isoTimestamp) {
    if (isoTimestamp.isEmpty) return 'Last Fetch: Date: N/A, Time: N/A';
    try {
      final dateTime = DateTime.parse(isoTimestamp).toLocal();
      final year = dateTime.year;
      final month = dateTime.month.toString().padLeft(2, '0');
      final day = dateTime.day.toString().padLeft(2, '0');

      int hour = dateTime.hour;
      final minute = dateTime.minute.toString().padLeft(2, '0');
      final second = dateTime.second.toString().padLeft(2, '0');
      final period = hour >= 12 ? 'PM' : 'AM';

      hour = hour % 12;
      if (hour == 0) hour = 12;
      final hourStr = hour.toString().padLeft(2, '0');

      return 'Last Fetch: Date: $year-$month-$day, Time: $hourStr:$minute:$second $period';
    } catch (_) {
      return 'Last Fetch: Date: N/A, Time: N/A';
    }
  }

  Widget _buildDashboard() {
    final current = currentSnapshot!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildBotBanner(),
        const SizedBox(height: 12),
        Text(current.asset, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 16),
        if (signalResult != null) _buildSignalCard(signalResult!),
        const SizedBox(height: 16),
        if (current.paperWallet != null) _buildPaperTradingCard(current.paperWallet!),
        if (current.paperWallet != null) const SizedBox(height: 16),
        if (current.btcPrice != null) _buildBtcPriceCard(current.btcPrice!, previousSnapshot?.btcPrice),
        const SizedBox(height: 16),
        if (current.coinglassFlows != null) _buildCoinglassCard(current.coinglassFlows!),
        if (current.coinglassFlows != null) const SizedBox(height: 16),
        if (current.arkhamIntelligence != null) _buildArkhamCard(current.arkhamIntelligence!),
        const SizedBox(height: 16),
        _buildMetricsTable(),
        const SizedBox(height: 24),
        Center(
          child: Text(
            _formatTimestamp(current.timestamp),
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBotBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.green.withOpacity(0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.green.withOpacity(0.3)),
      ),
      child: const Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.circle, color: Colors.green, size: 10),
          SizedBox(width: 8),
          Text(
            '🤖 AI BOT ACTIVE - 4-Hour Auto-Fetch & Auto-Trade',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.green),
          ),
        ],
      ),
    );
  }

  Widget _buildPaperTradingCard(PaperWalletState wallet) {
    final bool isProfit = wallet.realizedPnl >= 0;
    final colorPnl = isProfit ? Colors.green : Colors.red;

    return Card(
      color: Theme.of(context).colorScheme.secondaryContainer.withOpacity(0.15),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Row(
                  children: [
                    Icon(Icons.bolt, color: Colors.amber, size: 20),
                    SizedBox(width: 6),
                    Text('⚡ MICRO-PAPER AUTO-TRADER', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.amber.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    '\$40.00 PORTFOLIO',
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.amber),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _walletStat('Virtual Balance', '\$${wallet.currentBalance.toStringAsFixed(2)} USDT', Colors.blue),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _walletStat('Realized PnL', '${isProfit ? "+" : ""}\$${wallet.realizedPnl.toStringAsFixed(2)} (${wallet.realizedPnlPercent.toStringAsFixed(2)}%)', colorPnl),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _walletStat('Win Rate', '${wallet.winRate.toStringAsFixed(1)}%', Colors.purpleAccent),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (wallet.activePosition != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: (wallet.activePosition!.type == 'LONG' ? Colors.green : Colors.red).withOpacity(0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: (wallet.activePosition!.type == 'LONG' ? Colors.green : Colors.red).withOpacity(0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'ACTIVE POSITION: ${wallet.activePosition!.type}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            color: wallet.activePosition!.type == 'LONG' ? Colors.green : Colors.red,
                          ),
                        ),
                        Text(
                          'Risk: \$${wallet.activePosition!.riskAmount.toStringAsFixed(2)}',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Entry: \$${wallet.activePosition!.entryPrice.toStringAsFixed(2)} | TP: \$${wallet.activePosition!.takeProfit.toStringAsFixed(2)} | SL: \$${wallet.activePosition!.stopLoss.toStringAsFixed(2)}',
                      style: const TextStyle(fontSize: 11),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () async {
                          final updated = await CryptoQuantApiService.manualClosePosition();
                          if (updated != null && mounted) {
                            setState(() {
                              currentSnapshot = CryptoQuantModel(
                                asset: currentSnapshot!.asset,
                                timestamp: currentSnapshot!.timestamp,
                                exchangeInflowTotal: currentSnapshot!.exchangeInflowTotal,
                                exchangeOutflowTotal: currentSnapshot!.exchangeOutflowTotal,
                                exchangeReserve: currentSnapshot!.exchangeReserve,
                                openInterest: currentSnapshot!.openInterest,
                                fundingRates: currentSnapshot!.fundingRates,
                                longLiquidations: currentSnapshot!.longLiquidations,
                                shortLiquidations: currentSnapshot!.shortLiquidations,
                                btcPrice: currentSnapshot!.btcPrice,
                                arkhamIntelligence: currentSnapshot!.arkhamIntelligence,
                                coinglassFlows: currentSnapshot!.coinglassFlows,
                                paperWallet: updated,
                              );
                            });
                          }
                        },
                        icon: const Icon(Icons.close, size: 14),
                        label: const Text('MANUAL CLOSE', style: TextStyle(fontSize: 10)),
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.grey.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  '● CASH POSITION - Waiting for 4-Hour Auto-Fetch Signal',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.grey),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _walletStat(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withOpacity(0.2)),
      ),
      child: Column(
        children: [
          Text(label, style: const TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.grey)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: color)),
          ),
        ],
      ),
    );
  }

  Widget _buildCoinglassCard(CoinglassFlowData coinglass) {
    Color spotColor = Colors.grey;
    if (coinglass.spotFlowBias == 'SPOT_ACCUMULATION') {
      spotColor = Colors.green;
    } else if (coinglass.spotFlowBias == 'SPOT_SELLING_PRESSURE') {
      spotColor = Colors.red;
    }

    return Card(
      color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.3),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Row(
                  children: [
                    Icon(Icons.candlestick_chart_outlined, size: 18),
                    SizedBox(width: 6),
                    Text('COINGLASS FLOWS', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: spotColor.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    coinglass.spotFlowBias.replaceAll('_', ' '),
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: spotColor),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(coinglass.flowSummary, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _flowBox('Spot Netflow', '${coinglass.spotNetInflow >= 0 ? "+" : ""}${coinglass.spotNetInflow.toStringAsFixed(0)} BTC', spotColor),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _flowBox('Futures Netflow', '${coinglass.futuresNetInflow >= 0 ? "+" : ""}${coinglass.futuresNetInflow.toStringAsFixed(0)} BTC', Colors.orangeAccent),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _flowBox(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      child: Column(
        children: [
          Text(label, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text(value, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: color)),
        ],
      ),
    );
  }

  Widget _buildArkhamCard(ArkhamIntelligenceData arkham) {
    Color sentimentColor = Colors.grey;
    if (arkham.whaleSentiment == 'BULLISH_ACCUMULATION') {
      sentimentColor = Colors.green;
    } else if (arkham.whaleSentiment == 'BEARISH_DEPOSIT') {
      sentimentColor = Colors.red;
    }

    return Card(
      color: sentimentColor.withOpacity(0.08),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Row(
                  children: [
                    Icon(Icons.remove_red_eye_outlined, size: 18),
                    SizedBox(width: 6),
                    Text('ARKHAM INTELLIGENCE', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: sentimentColor.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    arkham.whaleSentiment.replaceAll('_', ' '),
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: sentimentColor),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(arkham.topEntityAction, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _arkhamMetric('CEX Inflows (Whale)', '+${arkham.whaleToCexFlow.toStringAsFixed(0)} BTC'),
                _arkhamMetric('CEX Outflows (Whale)', '+${arkham.cexToWhaleFlow.toStringAsFixed(0)} BTC'),
                _arkhamMetric('Stablecoins to CEX', '\$${(arkham.stablecoinToCexFlow / 1e6).toStringAsFixed(1)}M'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _arkhamMetric(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 10, color: Colors.grey)),
        const SizedBox(height: 2),
        Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
      ],
    );
  }

  Widget _buildMetricsTable() {
    final cur = currentSnapshot!;
    final prev = previousSnapshot;

    return Column(
      children: [
        _metricRow('Exchange Reserve', prev?.exchangeReserve.latestValue, cur.exchangeReserve.latestValue, 'BTC'),
        _metricRow('Exchange Inflow Total', prev?.exchangeInflowTotal.latestValue, cur.exchangeInflowTotal.latestValue, 'BTC'),
        _metricRow('Exchange Outflow Total', prev?.exchangeOutflowTotal.latestValue, cur.exchangeOutflowTotal.latestValue, 'BTC'),
        _metricRow('Open Interest', prev?.openInterest.latestValue, cur.openInterest.latestValue, 'USD'),
        _metricRow('Funding Rates', prev?.fundingRates.latestValue, cur.fundingRates.latestValue, '%', isRate: true),
        _metricRow('Long Liquidations', prev?.longLiquidations?.latestValue, cur.longLiquidations?.latestValue, 'BTC'),
        _metricRow('Short Liquidations', prev?.shortLiquidations?.latestValue, cur.shortLiquidations?.latestValue, 'BTC'),
      ],
    );
  }

  Widget _metricRow(String title, double? p, double? c, String u, {bool isRate = false}) {
    final double? effectiveC = c ?? p;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Column(
                    children: [
                      const Text('PREVIOUS', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.grey, letterSpacing: 0.5)),
                      const SizedBox(height: 4),
                      Container(
                        width: double.infinity,
                        height: 38,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(_fmt(p, u, isRate), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                      ),
                      const SizedBox(height: 6),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    children: [
                      const Text('CURRENT', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.grey, letterSpacing: 0.5)),
                      const SizedBox(height: 4),
                      Container(
                        width: double.infinity,
                        height: 38,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(_fmt(effectiveC, u, isRate), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                      ),
                      const SizedBox(height: 6),
                      SizedBox(
                        height: 20,
                        child: Center(
                          child: _percentageBadge(p, effectiveC),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _fmt(double? v, String u, bool isRate) {
    if (v == null) return 'N/A';
    if (isRate) return '${v.toStringAsFixed(6)}%';
    if (u == 'USD') {
      if (v >= 1e9) return '\$${(v / 1e9).toStringAsFixed(2)}B';
      if (v >= 1e6) return '\$${(v / 1e6).toStringAsFixed(2)}M';
      return '\$${v.toStringAsFixed(2)}';
    }
    return '${v.toStringAsFixed(2)} $u';
  }

  Widget _priceBadge(double? p, double? c) {
    if (p == null || c == null || p == 0) return const SizedBox.shrink();
    final diff = c - p;
    final ch = (diff / p) * 100;

    final color = diff > 0 ? Colors.green : (diff < 0 ? Colors.red : Colors.grey);
    final sign = diff > 0 ? "+" : (diff < 0 ? "-" : "");
    final diffStr = '$sign\$${diff.abs().toStringAsFixed(2)}';
    final pctStr = '$sign${ch.abs() < 0.01 && ch != 0 ? ch.abs().toStringAsFixed(3) : ch.abs().toStringAsFixed(2)}%';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.15),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        diff == 0 ? '0.00%' : '$diffStr ($pctStr)',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: color,
        ),
      ),
    );
  }

  Widget _percentageBadge(double? p, double? c) {
    if (p == null || c == null || p == 0) return const SizedBox.shrink();
    final diff = c - p;
    final ch = (diff / p) * 100;

    final color = diff > 0 ? Colors.green : (diff < 0 ? Colors.red : Colors.grey);
    final sign = diff > 0 ? "+" : "";
    final pctStr = '$sign${ch.abs() < 0.01 && ch != 0 ? ch.toStringAsFixed(3) : ch.toStringAsFixed(2)}%';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        pctStr,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: color,
        ),
      ),
    );
  }

  Widget _buildSignalCard(MarketSignalResult r) {
    Color col = _getSigCol(r.signal);
    return Card(
      color: col.withOpacity(0.12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(_getSigIcon(r.signal), size: 36, color: col),
                const SizedBox(width: 8),
                Text(r.title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: col)),
              ],
            ),
            const SizedBox(height: 12),
            // Confluence Score Bar
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('QUANT CONFLUENCE SCORE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 0.5)),
                    Text('${r.score}/100', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: col)),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: r.score / 100.0,
                    minHeight: 10,
                    backgroundColor: Colors.grey.withOpacity(0.2),
                    color: col,
                  ),
                ),
                if (r.sequenceDetails.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text('Sequence: ${r.sequenceDetails}', style: const TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: Colors.grey)),
                ],
              ],
            ),
            const SizedBox(height: 12),
            Text(r.explanation, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13)),
            if (r.scoreBreakdown.isNotEmpty) ...[
              const SizedBox(height: 12),
              ExpansionTile(
                dense: true,
                title: const Text('Score Breakdown (7 Tiers + Sequence)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                children: r.scoreBreakdown.map((item) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('• $item', style: const TextStyle(fontSize: 11)),
                  ),
                )).toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  IconData _getSigIcon(MarketSignal s) {
    switch (s) {
      case MarketSignal.bullish: return Icons.trending_up;
      case MarketSignal.bearish: return Icons.trending_down;
      case MarketSignal.shortSqueezeRisk: return Icons.rocket_launch;
      case MarketSignal.longSqueezeRisk: return Icons.warning_amber;
      case MarketSignal.conflictingSignals: return Icons.published_with_changes;
      default: return Icons.remove_circle_outline;
    }
  }

  Color _getSigCol(MarketSignal s) {
    switch (s) {
      case MarketSignal.bullish: return Colors.green;
      case MarketSignal.bearish: return Colors.red;
      case MarketSignal.shortSqueezeRisk: return Colors.orange;
      case MarketSignal.longSqueezeRisk: return Colors.deepOrange;
      case MarketSignal.conflictingSignals: return Colors.amber;
      default: return Colors.grey;
    }
  }

  Widget _buildBtcPriceCard(BtcPriceData current, BtcPriceData? previous) {
    final double? price = current.price ?? previous?.price;
    final double? prevPrice = previous?.price;
    final double change24h = current.changePercent24H ?? 0.0;
    final color24h = change24h > 0 ? Colors.green : (change24h < 0 ? Colors.red : Colors.grey);
    final sign24h = change24h > 0 ? "+" : "";

    return Card(
      color: Theme.of(context).colorScheme.primaryContainer.withOpacity(0.2),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            const Text('LIVE BTC PRICE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 0.5)),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  price != null ? '\$${price.toStringAsFixed(2)}' : 'N/A',
                  style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900),
                ),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: color24h.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '$sign24h${change24h.toStringAsFixed(2)}% 24h',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: color24h),
                  ),
                ),
              ],
            ),
            if (price != null && prevPrice != null) ...[
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text('Since Last Fetch: ', style: TextStyle(fontSize: 11, color: Colors.grey)),
                  _priceBadge(prevPrice, price),
                ],
              ),
            ],
            if (current.marketCap != null || current.volume != null) ...[
              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  if (current.volume != null)
                    Column(
                      children: [
                        const Text('24h Volume', style: TextStyle(fontSize: 10, color: Colors.grey)),
                        const SizedBox(height: 2),
                        Text(
                          '\$${(current.volume! / 1e9).toStringAsFixed(2)}B',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  if (current.marketCap != null)
                    Column(
                      children: [
                        const Text('Market Cap', style: TextStyle(fontSize: 10, color: Colors.grey)),
                        const SizedBox(height: 2),
                        Text(
                          '\$${(current.marketCap! / 1e9).toStringAsFixed(2)}B',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
