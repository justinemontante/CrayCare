import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/app_colors.dart';
import '../services/tank_service.dart';
import '../widgets/animated_banner_bubbles.dart';
import '../widgets/production/crayfish/crayfish_overview_tab.dart';
import '../widgets/production/crayfish/crayfish_sampling_tab.dart';
import '../widgets/production/crayfish/crayfish_trends_tab.dart';
import '../widgets/production/crayfish/crayfish_batch_list.dart';
import '../utils/length_units.dart';
import '../utils/snackbar_helper.dart';

class ProductionScreen extends StatefulWidget {
  const ProductionScreen({super.key});

  @override
  State<ProductionScreen> createState() => ProductionScreenState();
}

class ProductionScreenState extends State<ProductionScreen> {
  String _formatTimestamp(int ts) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ts);
    final months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final dateStr = '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
    final h = dt.hour > 12 ? dt.hour - 12 : (dt.hour == 0 ? 12 : dt.hour);
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    final timeStr = '$h:${dt.minute.toString().padLeft(2, '0')} $ampm';
    return '$dateStr · $timeStr';
  }

  int _crayfishTab = 0; // 0 = Overview, 1 = Sampling, 2 = Growth

  DateTime _lastEdited = DateTime.now();
  bool _setupModalOpen = false;
  bool _mortalityModalOpen = false;

  void switchToTab(int index) {
    if (index > 2) return;
    setState(() => _crayfishTab = index);
  }

  @override
  void initState() {
    super.initState();
    TankService.instance.addListener(_refreshUI);
  }

  @override
  void dispose() {
    TankService.instance.removeListener(_refreshUI);
    super.dispose();
  }

  void _refreshUI() {
    // Tank provisioning emits several service updates. Rebuilding the parent
    // view while its setup route is still mounted can detach inherited modal
    // dependencies out of order. Apply one refresh after the route closes.
    if (mounted && !_setupModalOpen && !_mortalityModalOpen) {
      setState(() => _lastEdited = DateTime.now());
    }
  }

  Future<void> _waitForModalDismissal(Animation<double>? animation) async {
    if (animation == null || animation.status == AnimationStatus.dismissed) {
      return;
    }

    final dismissed = Completer<void>();
    late final AnimationStatusListener listener;
    listener = (status) {
      if (status == AnimationStatus.dismissed) {
        animation.removeStatusListener(listener);
        if (!dismissed.isCompleted) dismissed.complete();
      }
    };
    animation.addStatusListener(listener);

    // Close the small race where the reverse animation finishes as the
    // listener is being attached.
    if (animation.status == AnimationStatus.dismissed) {
      animation.removeStatusListener(listener);
      if (!dismissed.isCompleted) dismissed.complete();
    }
    await dismissed.future;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      child: Column(
        children: [
          _buildHeader(),
          Expanded(child: _buildCrayfishContent()),
        ],
      ),
    );
  }

  Widget _buildCrayfishContent() {
    final tank = TankService.instance;
    final selectedBatchId = tank.selectedBatchId;

    if (selectedBatchId == null) {
      return Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: CrayfishBatchList(
                onNewBatch: () => _showSetupForm(isEdit: false),
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              GestureDetector(
                onTap: () => TankService.instance.selectBatch(null),
                child: Row(
                  children: [
                    Icon(
                      Icons.arrow_back_ios_new_rounded,
                      size: 14,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Batches',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        if (tank.isArchiveView) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: _buildArchivedBatchNotice(),
          ),
          const SizedBox(height: 7),
        ],
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: _buildCrayfishSubTabBar(),
        ),
        Expanded(child: _buildActiveCrayfishTab()),
      ],
    );
  }

  Widget _buildActiveCrayfishTab() {
    final batchKey = '${TankService.instance.selectedBatchId}_$_lastEdited';
    switch (_crayfishTab) {
      case 0:
        return OverviewTab(
          key: ValueKey('overview_$batchKey'),
          onShowInitModal: _showInitModal,
          onShowMortalityModal: _showMortalityModal,
          onShowEditModal: _showEditModal,
          onShowLogsModal: _showLogsModal,
          onShowCompleteBatchModal: _startNewBatch,
          onViewInitialSampleDetails: _openInitialBaselineDetails,
          hasSetup: TankService.instance.isInitialized,
          lastEdited: _lastEdited,
        );
      case 1:
        return SamplingTab(
          key: ValueKey('sampling_$batchKey'),
          lastEdited: _lastEdited,
        );
      case 2:
        return TrendsTab(
          key: ValueKey('trends_$batchKey'),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  void _openInitialBaselineDetails() {
    Future<void>(() async {
      await Future<void>.delayed(const Duration(milliseconds: 220));
      if (!mounted) return;
      setState(() => _crayfishTab = 1);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      showSamplingHistory(context, expandBaseline: true);
    });
  }

  Widget _buildHeader() {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFF8FFFF), // #f8ffff
            Color(0xFFF2FDFD), // #f2fdfd
            Color(0xFFE8FAFA), // #e8fafa
            Color(0xFFDAF4F5), // #daf4f5
          ],
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: AppShadows.brandCard,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          const Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBannerBubbles(),
            ),
          ),
          const Positioned(
            right: 0,
            bottom: 0,
            width: 170,
            height: 100,
            child: IgnorePointer(
              child: AnimatedBannerArt(
                assetPath: 'assets/images/crayfish_seaweed_tank.png',
                swayAmount: 0.030,
                breathAmount: 0.014,
                floatYAmount: 0.0,
                duration: Duration(milliseconds: 4200),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
            child: Row(
              children: [
                Container(
                  width: 4,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppColors.primary,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(width: 14),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Tank Management',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppColors.dark,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Production & Growth Tracking',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: AppColors.dark.withValues(alpha: 0.55),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCrayfishSubTabBar() {
    final subTabs = [
      (Icons.dashboard_rounded, 'Overview'),
      (Icons.speed_outlined, 'Sampling'),
      (Icons.trending_up_rounded, 'Growth'),
    ];
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.dark.withValues(alpha: 0.02),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          ...List.generate(subTabs.length, (i) {
            final isActive = _crayfishTab == i;
            return Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _crayfishTab = i),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: isActive ? Colors.white : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: isActive
                        ? [
                            BoxShadow(
                              color: AppColors.dark.withValues(alpha: 0.04),
                              blurRadius: 6,
                              offset: const Offset(0, 1),
                            ),
                          ]
                        : null,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        subTabs[i].$1,
                        size: 13,
                        color: isActive
                            ? AppColors.primary
                            : AppColors.dark.withValues(alpha: 0.45),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        subTabs[i].$2,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: isActive
                              ? AppColors.primary
                              : AppColors.dark.withValues(alpha: 0.45),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  void _showInitModal() => _showSetupForm(isEdit: false);

  void _startNewBatch() {
    _showSetupForm(isEdit: false);
  }

  void _showEditModal() {
    final tank = TankService.instance;
    if (tank.samplingHistory.any((entry) => !entry.isBaseline) ||
        tank.mortalityHistory.isNotEmpty ||
        tank.harvestRecords.isNotEmpty) {
      showBeautifulSnackbar(
        context,
        'Initialization can no longer be modified because operational records already exist.',
        false,
      );
      return;
    }
    _showSetupForm(isEdit: true);
  }

  Future<void> _showSetupForm({required bool isEdit}) async {
    if (_setupModalOpen) return;
    _setupModalOpen = true;

    SharedPreferences? draftPrefs;
    String? draftKey;
    Map<String, dynamic>? draft;
    final draftBaseBatchId = TankService.instance.currentBatchId;
    if (!isEdit) {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid != null) {
        draftKey = 'growout_setup_draft_$uid';
        try {
          draftPrefs = await SharedPreferences.getInstance();
          final rawDraft = draftPrefs.getString(draftKey);
          if (rawDraft != null) {
            final decoded = jsonDecode(rawDraft);
            if (decoded is Map<String, dynamic> &&
                (decoded['draftVersion'] == 2 ||
                    decoded['draftVersion'] == 3) &&
                decoded['baseBatchId'] == draftBaseBatchId) {
              draft = decoded;
            } else {
              await draftPrefs.remove(draftKey);
            }
          }
        } catch (_) {
          draft = null;
        }
      }
    }
    if (!mounted) {
      _setupModalOpen = false;
      return;
    }
    final batchNameCtrl = TextEditingController(
      text: isEdit
          ? (TankService.instance.selectedBatch?.batchId ?? '')
          : (draft?['batchName'] as String? ?? ''),
    );
    final countCtrl = TextEditingController(
      text: isEdit
          ? '${TankService.instance.initialCount}'
          : (draft?['population'] as String? ?? ''),
    );
    final sampleCountCtrl = TextEditingController(
      text: isEdit
          ? '${TankService.instance.sampleCount}'
          : (draft?['sampleSize'] as String? ?? ''),
    );
    final baseline = isEdit
        ? TankService.instance.samplingHistory
              .where((entry) => entry.isBaseline)
              .firstOrNull
        : null;
    final weightControllers = <TextEditingController>[];
    final lengthControllers = <TextEditingController>[];
    Animation<double>? setupModalAnimation;
    final draftWeights = (draft?['weights'] as List?)
        ?.map((value) => value?.toString() ?? '')
        .toList();
    final draftLengthsAreInches = draft?['draftVersion'] == 3;
    final draftLengths = (draft?['lengths'] as List?)
        ?.map(
          (value) => draftLengthsAreInches
              ? value?.toString() ?? ''
              : legacyCentimeterLengthTextToInches(value),
        )
        .toList();
    void resizeMeasurementControllers(int requested) {
      if (requested < 0 || requested > maxCrayfishMeasurementsPerSample) {
        return;
      }
      while (weightControllers.length < requested) {
        final index = weightControllers.length;
        weightControllers.add(
          TextEditingController(
            text: index < (baseline?.measurements.length ?? 0)
                ? baseline!.measurements[index].weightGrams.toString()
                : (draftWeights != null && index < draftWeights.length
                      ? draftWeights[index]
                      : ''),
          ),
        );
        lengthControllers.add(
          TextEditingController(
            text: index < (baseline?.measurements.length ?? 0)
                ? baseline!.measurements[index].lengthInches.toString()
                : (draftLengths != null && index < draftLengths.length
                      ? draftLengths[index]
                      : ''),
          ),
        );
      }
      while (weightControllers.length > requested) {
        final removedWeightController = weightControllers.removeLast();
        final removedLengthController = lengthControllers.removeLast();
        // The corresponding TextFields leave the tree on the setState below.
        // Keep their controllers alive until that frame has unmounted them.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          removedWeightController.dispose();
          removedLengthController.dispose();
        });
      }
    }

    resizeMeasurementControllers(int.tryParse(sampleCountCtrl.text) ?? 0);
    var isSaving = false;
    var showSampleValidation = false;
    var pendingDraftSave = Future<void>.value();

    void persistSetupDraft() {
      final prefs = draftPrefs;
      final key = draftKey;
      if (isEdit || isSaving || prefs == null || key == null) return;
      final value = jsonEncode({
        'draftVersion': 3,
        'baseBatchId': draftBaseBatchId,
        'batchName': batchNameCtrl.text,
        'population': countCtrl.text,
        'sampleSize': sampleCountCtrl.text,
        'weights': weightControllers
            .map((controller) => controller.text)
            .toList(),
        'lengths': lengthControllers
            .map((controller) => controller.text)
            .toList(),
      });
      // Queue writes so a slower older save cannot finish after a successful
      // initialization clears the draft and resurrect stale form contents.
      pendingDraftSave = pendingDraftSave
          .then((_) async => prefs.setString(key, value))
          .then((_) {})
          .catchError((Object _) {});
    }

    Future<void> clearSetupDraft() async {
      final prefs = draftPrefs;
      final key = draftKey;
      if (prefs == null || key == null) return;
      try {
        await pendingDraftSave;
        await prefs.remove(key);
      } catch (_) {
        // Initialization is already saved; a stale local draft is harmless.
      }
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      enableDrag: true,
      isDismissible: true,
      useSafeArea: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 260),
        reverseDuration: Duration(milliseconds: 220),
      ),
      builder: (ctx) {
        setupModalAnimation ??= ModalRoute.of(ctx)?.animation;
        return StatefulBuilder(
          builder: (ctx, setLocalState) {
            String? validateSample({bool? showMissing}) {
              final shouldShowMissing = showMissing ?? showSampleValidation;
              final popText = countCtrl.text.trim();
              final sampleText = sampleCountCtrl.text.trim();
              if (!shouldShowMissing && popText.isEmpty && sampleText.isEmpty) {
                return null;
              }
              final pop = int.tryParse(popText);
              final sample = int.tryParse(sampleText);
              if (popText.isNotEmpty && (pop == null || pop <= 0)) {
                return 'Initial population must be a positive whole number.';
              }
              if (sampleText.isNotEmpty && (sample == null || sample <= 0)) {
                return 'Sample size must be a positive whole number.';
              }
              if (shouldShowMissing && (pop == null || sample == null)) {
                return 'Enter the initial population and sample size.';
              }
              if (pop == null || sample == null) return null;
              if (sample > maxCrayfishMeasurementsPerSample) {
                return 'A sample can contain up to $maxCrayfishMeasurementsPerSample individual entries.';
              }
              if (sample > pop) {
                return 'Sample count ($sample) exceeds population ($pop).';
              }
              for (var i = 0; i < weightControllers.length; i++) {
                for (final controller in [
                  weightControllers[i],
                  lengthControllers[i],
                ]) {
                  final text = controller.text.trim();
                  if (text.isEmpty) {
                    if (shouldShowMissing) {
                      return 'Enter a positive weight and length for every crayfish.';
                    }
                    continue;
                  }
                  final value = double.tryParse(text);
                  if (value == null || !value.isFinite || value <= 0) {
                    return 'Crayfish ${i + 1} measurements must be positive numbers.';
                  }
                }
              }
              if (shouldShowMissing && weightControllers.length != sample) {
                return 'Add one measurement row for each crayfish in the sample.';
              }
              return null;
            }

            String? validateBatchName() {
              if (isEdit) return null;
              final name = batchNameCtrl.text.trim();
              if (name.isEmpty) return null;
              final nameKey = name.toLowerCase();
              final exists = TankService.instance.batches.any(
                (batch) => batch.batchId.trim().toLowerCase() == nameKey,
              );
              return exists ? 'This batch name is already in use.' : null;
            }

            String? validatePopulationField() {
              final text = countCtrl.text.trim();
              if (text.isEmpty) {
                return showSampleValidation ? 'Required' : null;
              }
              final value = int.tryParse(text);
              return value == null || value <= 0
                  ? 'Enter a positive whole number.'
                  : null;
            }

            String? validateSampleSizeField() {
              final text = sampleCountCtrl.text.trim();
              if (text.isEmpty) {
                return showSampleValidation ? 'Required' : null;
              }
              final value = int.tryParse(text);
              if (value == null || value <= 0) {
                return 'Enter a positive whole number.';
              }
              if (value > maxCrayfishMeasurementsPerSample) {
                return 'Maximum is $maxCrayfishMeasurementsPerSample.';
              }
              final population = int.tryParse(countCtrl.text.trim());
              if (population != null && value > population) {
                return 'Cannot exceed the population.';
              }
              return null;
            }

            String? validateMeasurementField(TextEditingController controller) {
              final valueText = controller.text.trim();
              if (valueText.isEmpty) {
                return showSampleValidation ? 'Required' : null;
              }
              final value = double.tryParse(valueText);
              if (value == null || !value.isFinite || value <= 0) {
                return 'Must be > 0.';
              }
              return null;
            }

            final sampleError = validateSample();
            final populationError = validatePopulationField();
            final sampleSizeError = validateSampleSizeField();
            final batchNameError = validateBatchName();
            final currentSampleSize =
                int.tryParse(sampleCountCtrl.text.trim()) ?? 0;
            final currentPopulation = int.tryParse(countCtrl.text.trim());

            void revalidate() {
              persistSetupDraft();
              setLocalState(() {});
            }

            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 5,
                        decoration: BoxDecoration(
                          color: AppColors.dark.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            Icons.tune_rounded,
                            size: 22,
                            color: AppColors.primary,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isEdit
                                  ? 'Edit Initialization'
                                  : 'Grow-Out Initialization',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                                color: AppColors.dark,
                              ),
                            ),
                            Text(
                              isEdit
                                  ? 'Update your tank setup data'
                                  : 'Set up your tank for the first time',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: AppColors.dark.withValues(alpha: 0.5),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    _buildBatchNameField(
                      batchNameCtrl,
                      errorText: batchNameError,
                      onChanged: revalidate,
                    ),
                    const SizedBox(height: 4),
                    _buildInfoCard(
                      Image.asset(
                        'assets/images/InitialPopulation.png',
                        width: 24,
                        height: 24,
                      ),
                      'Initial Population',
                      'Total stock count upon start',
                      countCtrl,
                      errorText: populationError,
                      onChanged: revalidate,
                    ),
                    _buildInfoCard(
                      Image.asset(
                        'assets/images/SampleCount.png',
                        width: 24,
                        height: 24,
                      ),
                      'Sample Size',
                      'Number of crayfish sampled',
                      sampleCountCtrl,
                      errorText: sampleSizeError,
                      onChanged: () {
                        resizeMeasurementControllers(
                          int.tryParse(sampleCountCtrl.text) ?? 0,
                        );
                        revalidate();
                      },
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed:
                            currentSampleSize >= 0 &&
                                currentSampleSize <
                                    maxCrayfishMeasurementsPerSample &&
                                (currentPopulation == null ||
                                    currentSampleSize < currentPopulation)
                            ? () {
                                final next = currentSampleSize + 1;
                                sampleCountCtrl.text = '$next';
                                resizeMeasurementControllers(next);
                                revalidate();
                              }
                            : null,
                        icon: const Icon(Icons.add_circle_outline, size: 18),
                        label: const Text('Add next crayfish'),
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.primary,
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Individual baseline measurements',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: AppColors.dark,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Enter each crayfish separately. Totals and averages are calculated automatically.',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.dark.withValues(alpha: 0.55),
                      ),
                    ),
                    const SizedBox(height: 8),
                    ...List.generate(weightControllers.length, (index) {
                      final weight = weightControllers[index].text.trim();
                      final length = lengthControllers[index].text.trim();
                      return Card(
                        margin: const EdgeInsets.only(bottom: 4),
                        elevation: 0,
                        color: AppColors.primary.withValues(alpha: 0.035),
                        shape: RoundedRectangleBorder(
                          side: BorderSide(
                            color: AppColors.primary.withValues(alpha: 0.12),
                          ),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: ExpansionTile(
                          key: ValueKey(
                            'baseline_crayfish_${index + 1}_${weightControllers.length}',
                          ),
                          initiallyExpanded:
                              index == weightControllers.length - 1,
                          tilePadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                          ),
                          childrenPadding: const EdgeInsets.fromLTRB(
                            12,
                            0,
                            12,
                            12,
                          ),
                          visualDensity: VisualDensity.compact,
                          title: Text(
                            'Crayfish ${index + 1}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: AppColors.dark,
                            ),
                          ),
                          subtitle: Text(
                            weight.isNotEmpty && length.isNotEmpty
                                ? '$weight g • $length in'
                                : 'Tap to enter weight and length',
                            style: TextStyle(
                              fontSize: 10,
                              color: AppColors.dark.withValues(alpha: 0.55),
                            ),
                          ),
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Weight (g)',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.dark,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      TextField(
                                        controller: weightControllers[index],
                                        keyboardType:
                                            const TextInputType.numberWithOptions(
                                              decimal: true,
                                              signed: false,
                                            ),
                                        inputFormatters: [
                                          FilteringTextInputFormatter.allow(
                                            RegExp(r'^\d*\.?\d*$'),
                                          ),
                                        ],
                                        onChanged: (_) => revalidate(),
                                        decoration: InputDecoration(
                                          hintText: '0.0',
                                          border: const OutlineInputBorder(),
                                          isDense: true,
                                          errorMaxLines: 1,
                                          errorStyle: const TextStyle(
                                            fontSize: 9,
                                            height: 1.1,
                                          ),
                                          errorText: validateMeasurementField(
                                            weightControllers[index],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Length (in)',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.dark,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      TextField(
                                        controller: lengthControllers[index],
                                        keyboardType:
                                            const TextInputType.numberWithOptions(
                                              decimal: true,
                                              signed: false,
                                            ),
                                        inputFormatters: [
                                          FilteringTextInputFormatter.allow(
                                            RegExp(r'^\d*\.?\d*$'),
                                          ),
                                        ],
                                        onChanged: (_) => revalidate(),
                                        decoration: InputDecoration(
                                          hintText: '0.0',
                                          border: const OutlineInputBorder(),
                                          isDense: true,
                                          errorMaxLines: 1,
                                          errorStyle: const TextStyle(
                                            fontSize: 9,
                                            height: 1.1,
                                          ),
                                          errorText: validateMeasurementField(
                                            lengthControllers[index],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    }),

                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed:
                            (sampleError != null ||
                                batchNameError != null ||
                                isSaving)
                            ? null
                            : () async {
                                final count = int.tryParse(countCtrl.text) ?? 0;
                                final sampleCount =
                                    int.tryParse(sampleCountCtrl.text) ?? 0;
                                final measurements = List.generate(
                                  weightControllers.length,
                                  (index) => CrayfishMeasurement(
                                    sampleNumber: index + 1,
                                    weightGrams:
                                        double.tryParse(
                                          weightControllers[index].text,
                                        ) ??
                                        double.nan,
                                    lengthInches:
                                        double.tryParse(
                                          lengthControllers[index].text,
                                        ) ??
                                        double.nan,
                                  ),
                                );

                                setLocalState(
                                  () => showSampleValidation = true,
                                );
                                if (count > 0 &&
                                    sampleCount > 0 &&
                                    validateSample(showMissing: true) == null &&
                                    batchNameError == null) {
                                  setLocalState(() => isSaving = true);
                                  try {
                                    if (!isEdit &&
                                        TankService.instance.currentBatchId !=
                                            draftBaseBatchId) {
                                      throw StateError(
                                        'The current batch changed while this form was open. Close and reopen setup before saving.',
                                      );
                                    }
                                    await TankService.instance
                                        .initializeGrowOut(
                                          count,
                                          measurements,
                                          isEdit
                                              ? TankService
                                                    .instance
                                                    .stockingDate
                                              : DateTime.now(),
                                          batchName: batchNameCtrl.text.trim(),
                                          editExisting: isEdit,
                                        );
                                    await pendingDraftSave;
                                    await clearSetupDraft();
                                  } catch (e) {
                                    if (ctx.mounted) {
                                      setLocalState(() => isSaving = false);
                                      showBeautifulSnackbar(
                                        ctx,
                                        e.toString().replaceFirst(
                                          'Exception: ',
                                          '',
                                        ),
                                        false,
                                      );
                                    }
                                    return;
                                  }
                                  if (ctx.mounted) Navigator.pop(ctx);
                                  if (mounted) {
                                    showBeautifulSnackbar(
                                      context,
                                      isEdit
                                          ? 'Setup beautifully updated!'
                                          : 'Grow-out successfully initialized!',
                                      true,
                                    );
                                  }
                                }
                              },
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              sampleError != null || batchNameError != null
                              ? AppColors.dark.withValues(alpha: 0.2)
                              : AppColors.primary,
                          foregroundColor:
                              sampleError != null || batchNameError != null
                              ? Colors.white.withValues(alpha: 0.4)
                              : Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          elevation: 0,
                        ),
                        child: isSaving
                            ? const SizedBox(
                                height: 18,
                                width: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : Text(
                                isEdit
                                    ? 'Update Initialization'
                                    : 'Initialize Grow-Out',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            );
          },
        );
      },
    ).whenComplete(() async {
      await pendingDraftSave;
      // The sheet future completes as the reverse transition starts. Wait for
      // the route to finish dismissing before disposing controllers still
      // attached to its TextFields.
      await _waitForModalDismissal(setupModalAnimation);
      await WidgetsBinding.instance.endOfFrame;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        batchNameCtrl.dispose();
        countCtrl.dispose();
        sampleCountCtrl.dispose();
        for (final controller in weightControllers) {
          controller.dispose();
        }
        for (final controller in lengthControllers) {
          controller.dispose();
        }
        if (!mounted) return;
        setState(() {
          _setupModalOpen = false;
          _lastEdited = DateTime.now();
        });
      });
    });
  }

  Widget _buildBatchNameField(
    TextEditingController controller, {
    String? errorText,
    VoidCallback? onChanged,
  }) {
    final hasError = errorText != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              'Batch Name',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 11,
                color: AppColors.dark.withValues(alpha: 0.7),
              ),
            ),
          ),
          TextField(
            controller: controller,
            textCapitalization: TextCapitalization.words,
            onChanged: (_) => onChanged?.call(),
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.dark,
            ),
            decoration: InputDecoration(
              hintText: 'e.g. Spring Batch 2026',
              hintStyle: TextStyle(
                color: AppColors.dark.withValues(alpha: 0.3),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 14,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: hasError
                      ? AppColors.critical
                      : AppColors.dark.withValues(alpha: 0.5),
                  width: 1.5,
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: hasError
                      ? AppColors.critical
                      : AppColors.dark.withValues(alpha: 0.5),
                  width: 1.5,
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(
                  color: AppColors.primary,
                  width: 2,
                ),
              ),
              errorText: errorText,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoCard(
    Widget iconWidget,
    String title,
    String subtitle,
    TextEditingController controller, {
    String? errorText,
    VoidCallback? onChanged,
  }) {
    final hasError = errorText != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: hasError
                          ? AppColors.critical.withValues(alpha: 0.12)
                          : AppColors.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: iconWidget,
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                          color: hasError ? AppColors.critical : AppColors.dark,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 9,
                          color: hasError
                              ? AppColors.critical.withValues(alpha: 0.6)
                              : AppColors.dark.withValues(alpha: 0.5),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const Spacer(),
              SizedBox(
                width: 100,
                child: TextField(
                  controller: controller,
                  onChanged: (_) => onChanged?.call(),
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                  ],
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 14,
                    color: hasError ? AppColors.critical : AppColors.primary,
                  ),
                  decoration: InputDecoration(
                    hintText: '0',
                    hintStyle: TextStyle(
                      color: hasError
                          ? AppColors.critical.withValues(alpha: 0.3)
                          : AppColors.dark.withValues(alpha: 0.2),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(
                        color: hasError
                            ? AppColors.critical.withValues(alpha: 0.6)
                            : AppColors.dark.withValues(alpha: 0.3),
                        width: 1.5,
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(
                        color: hasError
                            ? AppColors.critical.withValues(alpha: 0.6)
                            : AppColors.dark.withValues(alpha: 0.3),
                        width: 1.5,
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(
                        color: hasError
                            ? AppColors.critical
                            : AppColors.primary,
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (hasError)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 4),
              child: Row(
                children: [
                  Icon(
                    Icons.error_outline_rounded,
                    size: 12,
                    color: AppColors.critical.withValues(alpha: 0.8),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      errorText,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: AppColors.critical.withValues(alpha: 0.8),
                        height: 1.3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _showMortalityModal() async {
    if (_mortalityModalOpen) return;
    _mortalityModalOpen = true;

    final countCtrl = TextEditingController();
    final liveCount = TankService.instance.inTankCount;
    var savingMortality = false;
    int? loggedMortality;

    try {
      loggedMortality = await showModalBottomSheet<int>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        sheetAnimationStyle: const AnimationStyle(
          duration: Duration(milliseconds: 260),
          reverseDuration: Duration(milliseconds: 220),
        ),
        builder: (ctx) {
          return StatefulBuilder(
            builder: (ctx, setLocalState) {
              final mortalityVal = int.tryParse(countCtrl.text) ?? 0;
              final String? errorText = mortalityVal > liveCount
                  ? 'Cannot exceed current live count ($liveCount).'
                  : null;

              void revalidate() => setLocalState(() {});

              return Padding(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.of(ctx).viewInsets.bottom,
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 5,
                          decoration: BoxDecoration(
                            color: AppColors.dark.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Log Mortality',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                                color: AppColors.critical,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () => _showMortalityHistory(ctx),
                            icon: const Icon(Icons.history_rounded, size: 16),
                            label: const Text('History'),
                            style: TextButton.styleFrom(
                              foregroundColor: AppColors.dark.withValues(
                                alpha: 0.65,
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Record the number of dead crayfish found in the tank.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.dark.withValues(alpha: 0.5),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _buildModalInput(
                        'Number of Dead Crayfish',
                        'e.g. 5',
                        countCtrl,
                        hasError: errorText != null,
                        onChanged: revalidate,
                        integerOnly: true,
                      ),
                      if (errorText != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12, left: 4),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(
                                  color: AppColors.critical.withValues(
                                    alpha: 0.12,
                                  ),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Icon(
                                  Icons.error_outline_rounded,
                                  size: 14,
                                  color: AppColors.critical,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                errorText,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.critical.withValues(
                                    alpha: 0.85,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed:
                              errorText == null &&
                                  mortalityVal > 0 &&
                                  !savingMortality
                              ? () async {
                                  // Guard against double taps — one log per tap.
                                  setLocalState(() => savingMortality = true);
                                  try {
                                    await TankService.instance.addMortality(
                                      mortalityVal,
                                    );
                                  } catch (e) {
                                    if (!ctx.mounted) return;
                                    setLocalState(
                                      () => savingMortality = false,
                                    );
                                    showBeautifulSnackbar(
                                      ctx,
                                      'Failed to log mortality: ${e.toString().replaceFirst('Exception: ', '')}',
                                      false,
                                    );
                                    return;
                                  }
                                  if (!ctx.mounted) return;
                                  Navigator.pop(ctx, mortalityVal);
                                }
                              : null,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: errorText != null
                                ? AppColors.dark.withValues(alpha: 0.2)
                                : AppColors.critical,
                            foregroundColor: errorText != null
                                ? Colors.white.withValues(alpha: 0.4)
                                : Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            elevation: 0,
                          ),
                          child: const Text(
                            'Confirm Logging',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
    } finally {
      // Keep the parent refresh suppressed until the sheet's reverse
      // transition has finished. The route result can arrive as dismissal
      // starts, while its inherited dependents are still mounted.
      await Future<void>.delayed(const Duration(milliseconds: 260));
      countCtrl.dispose();
      _mortalityModalOpen = false;
      if (mounted) {
        setState(() => _lastEdited = DateTime.now());
      }
    }
    if (loggedMortality != null && mounted) {
      showBeautifulSnackbar(
        context,
        'Mortality of $loggedMortality successfully logged.',
        true,
      );
    }
  }

  bool _isSameCalendarDay(DateTime first, DateTime second) =>
      first.year == second.year &&
      first.month == second.month &&
      first.day == second.day;

  void _showMortalityHistory(BuildContext context) {
    final service = TankService.instance;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 260),
        reverseDuration: Duration(milliseconds: 220),
      ),
      builder: (sheetContext) => AnimatedBuilder(
        animation: service,
        builder: (context, _) {
          final records = service.mortalityHistory.reversed.toList();
          final latestCanBeEdited =
              records.isNotEmpty &&
              _isSameCalendarDay(records.first.date, DateTime.now()) &&
              !service.isArchiveView;
          return Container(
            height: MediaQuery.of(context).size.height * 0.55,
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Column(
              children: [
                Container(
                  margin: const EdgeInsets.only(top: 10),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.dark.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.healing_rounded,
                        size: 18,
                        color: AppColors.critical,
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'Mortality History',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppColors.dark,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${records.length} recorded',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.dark.withValues(alpha: 0.5),
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: records.isEmpty
                      ? Center(
                          child: Text(
                            'No mortality records yet',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppColors.dark.withValues(alpha: 0.4),
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          itemCount: records.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (context, index) {
                            final record = records[index];
                            const months = [
                              'Jan',
                              'Feb',
                              'Mar',
                              'Apr',
                              'May',
                              'Jun',
                              'Jul',
                              'Aug',
                              'Sep',
                              'Oct',
                              'Nov',
                              'Dec',
                            ];
                            final dateLabel =
                                '${months[record.date.month - 1]} ${record.date.day}, ${record.date.year}';
                            final canEdit = index == 0 && latestCanBeEdited;
                            return Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.dark.withValues(alpha: 0.02),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: AppColors.dark.withValues(alpha: 0.08),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          dateLabel,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.dark,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          '${record.count} crayfish recorded',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: AppColors.dark.withValues(
                                              alpha: 0.6,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (canEdit)
                                    TextButton.icon(
                                      onPressed: () => _showEditMortalityDialog(
                                        sheetContext,
                                        record.count,
                                      ),
                                      icon: const Icon(
                                        Icons.edit_rounded,
                                        size: 14,
                                      ),
                                      label: const Text('Edit'),
                                      style: TextButton.styleFrom(
                                        foregroundColor: AppColors.critical,
                                        visualDensity: VisualDensity.compact,
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showEditMortalityDialog(BuildContext context, int currentCount) {
    final controller = TextEditingController(text: currentCount.toString());
    var saving = false;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Edit Latest Mortality'),
          content: TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              labelText: 'Mortality count',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      final count = int.tryParse(controller.text) ?? 0;
                      if (count <= 0) {
                        showBeautifulSnackbar(
                          dialogContext,
                          'Enter a valid mortality count.',
                          false,
                        );
                        return;
                      }
                      setDialogState(() => saving = true);
                      final messenger = ScaffoldMessenger.of(context);
                      try {
                        await TankService.instance.updateLastMortalityEntry(
                          count,
                        );
                      } catch (error) {
                        if (!dialogContext.mounted) return;
                        setDialogState(() => saving = false);
                        showBeautifulSnackbar(
                          dialogContext,
                          'Failed to update: ${error.toString().replaceFirst('Exception: ', '')}',
                          false,
                        );
                        return;
                      }
                      if (!dialogContext.mounted) return;
                      Navigator.pop(dialogContext);
                      showBeautifulSnackbarWithMessenger(
                        messenger,
                        'Mortality updated to $count.',
                        true,
                      );
                    },
              child: saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Save Changes'),
            ),
          ],
        ),
      ),
    );
  }

  void _showLogsModal() {
    final tankService = TankService.instance;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 260),
        reverseDuration: Duration(milliseconds: 220),
      ),
      builder: (ctx) {
        return AnimatedBuilder(
          animation: tankService,
          builder: (context, _) {
            final activities = tankService.activities;
            final halfHeight = MediaQuery.of(context).size.height * 0.5;
            return SizedBox(
              height: halfHeight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 5,
                        decoration: BoxDecoration(
                          color: AppColors.dark.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        const Text(
                          'Activity Logs',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            color: AppColors.dark,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${activities.length} entries',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppColors.dark.withValues(alpha: 0.4),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (activities.isEmpty)
                      const Expanded(
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.receipt_long_rounded, size: 40),
                              SizedBox(height: 12),
                              Text(
                                'No logs yet',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      Expanded(
                        child: ListView.separated(
                          itemCount: activities.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (_, i) {
                            final act = activities[i];
                            final isMortality = act.type == 'mortality';
                            final isHarvest = act.type == 'harvest';

                            IconData icon;
                            Color color;
                            switch (act.type) {
                              case 'init':
                                icon = Icons.inventory_2_rounded;
                                color = AppColors.primary;
                                break;
                              case 'mortality':
                                icon = Icons.warning_rounded;
                                color = AppColors.critical;
                                break;
                              case 'edit':
                                icon = Icons.edit_rounded;
                                color = AppColors.warning;
                                break;
                              case 'sampling':
                                icon = Icons.biotech_rounded;
                                color = AppColors.success;
                                break;
                              case 'harvest':
                                icon = Icons.archive_rounded;
                                color = AppColors.success;
                                break;
                              default:
                                icon = Icons.circle_rounded;
                                color = AppColors.darkWith(0.3);
                            }

                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: isHarvest
                                    ? AppColors.success.withValues(alpha: 0.06)
                                    : isMortality
                                    ? AppColors.criticalWith(0.04)
                                    : AppColors.primaryWith(0.04),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isHarvest
                                      ? AppColors.success.withValues(alpha: 0.2)
                                      : isMortality
                                      ? AppColors.criticalWith(0.15)
                                      : AppColors.darkWith(0.06),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                      color: color.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(icon, size: 18, color: color),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          act.action,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.dark,
                                          ),
                                          softWrap: true,
                                        ),
                                        if (act.abw != null &&
                                            act.avgLengthInches != null)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 3,
                                            ),
                                            child: Text(
                                              'ABW: ${act.abw!.toStringAsFixed(2)} g  |  ABL: ${act.avgLengthInches!.toStringAsFixed(2)} in',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.success,
                                              ),
                                            ),
                                          ),
                                        Text(
                                          act.date.isNotEmpty
                                              ? '${act.date} · ${act.time}'
                                              : _formatTimestamp(act.timestamp),
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w500,
                                            color: AppColors.dark.withValues(
                                              alpha: 0.4,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: color.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      act.type == 'init'
                                          ? 'Initialization'
                                          : act.type[0].toUpperCase() +
                                                act.type.substring(1),
                                      style: TextStyle(
                                        fontSize: 8,
                                        fontWeight: FontWeight.w700,
                                        color: color,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: () => Navigator.pop(ctx),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          elevation: 0,
                        ),
                        child: const Text(
                          'Close',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildArchivedBatchNotice() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E8),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFEAD7A8)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.lock_outline_rounded,
            size: 16,
            color: Color(0xFF8A6418),
          ),
          const SizedBox(width: 7),
          const Expanded(
            child: Text(
              'Archived batch · view only',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Color(0xFF725516),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModalInput(
    String label,
    String hint,
    TextEditingController controller, {
    bool hasError = false,
    VoidCallback? onChanged,
    bool isText = false,
    bool integerOnly = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: hasError ? AppColors.critical : AppColors.dark,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: controller,
            onChanged: (_) => onChanged?.call(),
            keyboardType: isText
                ? TextInputType.text
                : integerOnly
                ? TextInputType.number
                : const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: isText
                ? null
                : integerOnly
                ? [FilteringTextInputFormatter.digitsOnly]
                : [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*$'))],
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: hasError ? AppColors.critical : AppColors.dark,
            ),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(
                color: hasError
                    ? AppColors.critical.withValues(alpha: 0.3)
                    : AppColors.dark.withValues(alpha: 0.3),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 14,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: hasError
                      ? AppColors.critical.withValues(alpha: 0.6)
                      : AppColors.dark.withValues(alpha: 0.5),
                  width: 1.5,
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: hasError
                      ? AppColors.critical.withValues(alpha: 0.6)
                      : AppColors.dark.withValues(alpha: 0.5),
                  width: 1.5,
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: hasError ? AppColors.critical : AppColors.primary,
                  width: 2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
