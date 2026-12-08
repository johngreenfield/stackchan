/*
SPDX-FileCopyrightText: 2026 M5Stack Technology CO LTD
SPDX-License-Identifier: MIT
*/

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dio/dio.dart';
import 'package:stack_chan/network/urls.dart';
import 'package:stack_chan/util/value_constant.dart';
import 'package:stack_chan/view/popup/server_config_page.dart';
import 'package:stack_chan/view/util/popup.dart';
import 'package:stack_chan/view/util/theme_setting.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:get/get.dart';
import 'package:stack_chan/app_state.dart';
import 'package:stack_chan/view/home/avatar.dart';
import 'package:stack_chan/view/home/monitoring_camera.dart';
import 'package:stack_chan/view/popup/motion.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../util/custom_colors.dart';
import '../util/gradation_page_background.dart';
import 'dance_list_page.dart';

class StackChan extends StatefulWidget {
  const StackChan({super.key, required this.bottomSafeArea});

  final double bottomSafeArea;

  @override
  State<StatefulWidget> createState() => _StackChanState();
}

class _StackChanState extends State<StackChan> with WidgetsBindingObserver {
  RxString deviceStatus = "".obs;

  final Dio _bridgeDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
      sendTimeout: const Duration(seconds: 5),
    ),
  );

  bool _isBridgeConfigured = false;
  bool _isLoadingStatus = false;
  String _bridgeToken = '';
  Map<String, dynamic>? _bridgeStatus;
  String? _bridgeError;
  Timer? _statusTimer;
  bool _isForeground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (AppState.shared.isLogin.value) {
      AppState.shared.getDevices();
    }
    unawaited(_loadBridgeConfigAndPoll());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _statusTimer?.cancel();
    _bridgeDio.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isForeground = true;
      if (_isBridgeConfigured) {
        _startStatusPolling();
        unawaited(_fetchBridgeStatus());
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _isForeground = false;
      _statusTimer?.cancel();
      _statusTimer = null;
    }
  }

  Future<void> _loadBridgeConfigAndPoll() async {
    await Urls.loadFromPrefs();
    final savedToken =
        (await AppState.asyncPrefs.getString(ValueConstant.token))?.trim() ??
            '';
    final effectiveToken =
        savedToken.isNotEmpty ? savedToken : ValueConstant.bridgeToken;
    final hasHost =
        Urls.rawPublicHost.isNotEmpty || Urls.rawLanHost.isNotEmpty;
    final configured = hasHost && effectiveToken.isNotEmpty;

    if (!mounted) return;
    setState(() {
      _bridgeToken = effectiveToken;
      _isBridgeConfigured = configured;
      if (!configured) {
        _bridgeStatus = null;
        _bridgeError = null;
      }
    });

    if (configured) {
      _startStatusPolling();
      await _fetchBridgeStatus();
    } else {
      _statusTimer?.cancel();
      _statusTimer = null;
    }
  }

  void _startStatusPolling() {
    _statusTimer?.cancel();
    if (!_isBridgeConfigured || !_isForeground) return;
    _statusTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted && _isForeground && _isBridgeConfigured) {
        unawaited(_fetchBridgeStatus());
      }
    });
  }

  Future<void> _fetchBridgeStatus() async {
    if (!_isBridgeConfigured || _isLoadingStatus) return;
    if (mounted) {
      setState(() => _isLoadingStatus = true);
    }

    try {
      final url = '${Urls.getFileUrl()}api/status';
      final response = await _bridgeDio.get<dynamic>(
        url,
        options: Options(
          headers: <String, dynamic>{
            if (_bridgeToken.isNotEmpty)
              ValueConstant.authorization: 'Bearer $_bridgeToken',
          },
        ),
      );
      if (!mounted) return;
      if (response.data is Map<String, dynamic>) {
        setState(() {
          _bridgeStatus = response.data as Map<String, dynamic>;
          _bridgeError = null;
        });
      } else {
        setState(() {
          _bridgeStatus = null;
          _bridgeError = 'Unexpected response from bridge';
        });
      }
    } on DioException catch (e) {
      if (!mounted) return;
      final code = e.response?.statusCode;
      setState(() {
        _bridgeStatus = null;
        if (code == 401 || code == 403) {
          _bridgeError = 'Auth error ($code) — check Bridge Token';
        } else {
          _bridgeError = 'Bridge offline or unreachable';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _bridgeStatus = null;
        _bridgeError = 'Bridge offline or unreachable';
      });
    } finally {
      if (mounted) {
        setState(() => _isLoadingStatus = false);
      }
    }
  }

  Future<void> _openBridgeSettings() async {
    await showCustomCupertinoSheet(
      context: context,
      useNestedNavigation: false,
      scrollableBuilder: (context, scrollController) {
        return const ServerConfigPage(isWelCome: false);
      },
    );
    await _loadBridgeConfigAndPoll();
  }

  Future<void> _openRemoteControl() async {
    if (AppState.shared.deviceMac.isNotEmpty) {
      showCustomCupertinoSheet(
        context: context,
        scrollableBuilder: (context, scrollController) {
          return Motion(scrollController: scrollController);
        },
      );
      return;
    }
    final uri = Uri.tryParse(Urls.getFileUrl());
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _openBridgeChatDialog() async {
    final controller = TextEditingController();
    String? replyText;
    String? errorText;
    bool sending = false;

    try {
      await showCupertinoDialog<void>(
        context: context,
        builder: (dialogContext) {
          return StatefulBuilder(
            builder: (dialogContext, setDialogState) {
              return CupertinoAlertDialog(
                title: const Text('Chat with Stack-chan'),
                content: Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CupertinoTextField(
                        controller: controller,
                        placeholder: 'Ask Stack-chan anything...',
                        maxLines: 2,
                        minLines: 1,
                        autofocus: true,
                        decoration: ThemeSetting.dialogTextFieldDecoration(
                          dialogContext,
                        ),
                      ),
                      if (sending)
                        const Padding(
                          padding: EdgeInsets.only(top: 10),
                          child: CupertinoActivityIndicator(),
                        ),
                      if (replyText != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                            replyText!,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      if (errorText != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                            errorText!,
                            style: const TextStyle(
                              fontSize: 13,
                              color: CupertinoColors.destructiveRed,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                actions: [
                  CupertinoDialogAction(
                    onPressed: () => Navigator.maybePop(dialogContext),
                    child: const Text('Close'),
                  ),
                  CupertinoDialogAction(
                    isDefaultAction: true,
                    onPressed: sending
                        ? null
                        : () async {
                            final text = controller.text.trim();
                            if (text.isEmpty) return;
                            setDialogState(() {
                              sending = true;
                              errorText = null;
                            });
                            try {
                              final res = await _bridgeDio.post<dynamic>(
                                '${Urls.getFileUrl()}api/chat',
                                data: <String, dynamic>{'text': text},
                                options: Options(
                                  receiveTimeout: const Duration(seconds: 180),
                                  headers: <String, dynamic>{
                                    if (_bridgeToken.isNotEmpty)
                                      ValueConstant.authorization:
                                          'Bearer $_bridgeToken',
                                  },
                                ),
                              );
                              if (!dialogContext.mounted) return;
                              final data = res.data;
                              setDialogState(() {
                                sending = false;
                                replyText = data is Map<String, dynamic>
                                    ? (data['reply_text']?.toString() ?? 'Sent')
                                    : 'Sent';
                              });
                            } on DioException catch (e) {
                              if (!dialogContext.mounted) return;
                              final detail = e.response?.data is Map
                                  ? (e.response?.data as Map)['detail']
                                      ?.toString()
                                  : null;
                              setDialogState(() {
                                sending = false;
                                errorText =
                                    detail ?? 'Failed to reach OpenClaw bridge';
                              });
                            } catch (_) {
                              if (!dialogContext.mounted) return;
                              setDialogState(() {
                                sending = false;
                                errorText = 'Failed to reach OpenClaw bridge';
                              });
                            }
                          },
                    child: const Text('Send'),
                  ),
                ],
              );
            },
          );
        },
      );
    } finally {
      controller.dispose();
    }
  }

  Widget _buildStatusDot(Color color) {
    return Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }

  Widget _buildStatusRow(String label, bool online, {String? detail}) {
    final color = online
        ? CupertinoColors.activeGreen.resolveFrom(context)
        : CupertinoColors.systemRed.resolveFrom(context);
    return Row(
      children: [
        _buildStatusDot(color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              color: CupertinoColors.label.resolveFrom(context),
            ),
          ),
        ),
        Text(
          detail ?? (online ? 'Online' : 'Offline'),
          style: TextStyle(
            fontSize: 13,
            color: CupertinoColors.secondaryLabel.resolveFrom(context),
          ),
        ),
      ],
    );
  }

  Widget _buildPairedBridgeCard() {
    final status = _bridgeStatus;
    final openclawConnected = status?['openclaw_connected'] == true;
    final xiaozhiCount = (status?['xiaozhi_clients'] as num?)?.toInt() ?? 0;
    final avatarCount = (status?['stackchan_clients'] as num?)?.toInt() ?? 0;
    final deviceName = (status?['device_name'] as String?)?.trim();
    final displayTitle = (deviceName != null && deviceName.isNotEmpty)
        ? deviceName
        : (AppState.shared.deviceInfo.value?.getDisplayName() ??
            'Paired Stack-chan');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: CupertinoColors.secondarySystemGroupedBackground
            .resolveFrom(context),
        borderRadius: BorderRadius.circular(ThemeSetting.mediumCardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Image.asset("assets/image1.png", width: 52, height: 52),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayTitle,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: CupertinoColors.label.resolveFrom(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      Urls.getFileUrl(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color:
                            CupertinoColors.secondaryLabel.resolveFrom(context),
                      ),
                    ),
                  ],
                ),
              ),
              if (_isLoadingStatus)
                const CupertinoActivityIndicator()
              else
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(32, 32),
                  onPressed: _fetchBridgeStatus,
                  child: const Icon(CupertinoIcons.refresh, size: 20),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (_bridgeError != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: CupertinoColors.systemRed
                    .resolveFrom(context)
                    .withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                _bridgeError!,
                style: TextStyle(
                  fontSize: 13,
                  color: CupertinoColors.systemRed.resolveFrom(context),
                ),
              ),
            )
          else ...[
            _buildStatusRow('OpenClaw Gateway', openclawConnected),
            const SizedBox(height: 6),
            _buildStatusRow(
              'XiaoZhi Voice WS',
              xiaozhiCount > 0,
              detail: xiaozhiCount > 0 ? '$xiaozhiCount connected' : 'Idle',
            ),
            const SizedBox(height: 6),
            _buildStatusRow(
              'Avatar Device WS',
              avatarCount > 0,
              detail: avatarCount > 0 ? '$avatarCount connected' : 'Offline',
            ),
          ],
          const SizedBox(height: 14),
          Row(
            spacing: 10,
            children: [
              Expanded(
                child: CupertinoButton.filled(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  borderRadius: BorderRadius.circular(12),
                  onPressed: _openRemoteControl,
                  child: const Text(
                    'Remote Control',
                    style: TextStyle(fontSize: 14, color: CupertinoColors.white),
                  ),
                ),
              ),
              Expanded(
                child: CupertinoButton.tinted(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  borderRadius: BorderRadius.circular(12),
                  onPressed: _openBridgeChatDialog,
                  child: const Text('Chat', style: TextStyle(fontSize: 14)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNavOverflowMenu() {
    return CupertinoMenuAnchor(
      constraints: const BoxConstraints.tightFor(width: 230),
      consumeOutsideTaps: true,
      overlayPadding: MediaQuery.viewPaddingOf(context),
      menuChildren: [
        CupertinoMenuItem(
          leading: const Icon(CupertinoIcons.slider_horizontal_3),
          onPressed: _openBridgeSettings,
          child: const Text('Bridge Settings / Re-pair'),
        ),
        CupertinoMenuItem(
          leading: const Icon(CupertinoIcons.add_circled),
          onPressed: () {
            AppState.shared.showBindingDevice(context);
          },
          child: const Text('Add / Pair Device'),
        ),
        if (AppState.shared.deviceMac.isNotEmpty)
          CupertinoMenuItem(
            leading: const Icon(CupertinoIcons.trash),
            isDestructiveAction: true,
            onPressed: showUnbindingPopup,
            child: const Text('Unbind Device'),
          ),
      ],
      builder: (context, controller, child) {
        return CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: const Size(36, 36),
          onPressed: () {
            if (controller.isOpen) {
              controller.close();
            } else {
              controller.open();
            }
          },
          child: const Icon(CupertinoIcons.ellipsis_circle, size: 24),
        );
      },
    );
  }

  // Show the device actions sheet.
  Future<void> showUnbindingPopup() async {
    showCupertinoModalPopup(
      context: context,
      builder: (context) {
        return CupertinoActionSheet(
          title: Text(AppState.shared.deviceInfo.value?.name ?? "StackChan"),
          cancelButton: CupertinoActionSheetAction(
            onPressed: () {
              Navigator.maybePop(context);
            },
            child: const Text("Cancel"),
          ),
          actions: [
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.maybePop(context);
                showCupertinoDialog(
                  context: context,
                  builder: (context) {
                    return CupertinoAlertDialog(
                      title: const Text('Unbind Confirmation'),
                      content: const Text(
                        'Are you sure you want to unbind this device?',
                      ),
                      actions: [
                        CupertinoDialogAction(
                          child: const Text('Cancel'),
                          onPressed: () {
                            Navigator.maybePop(context);
                          },
                        ),
                        CupertinoDialogAction(
                          isDestructiveAction: true,
                          onPressed: () {
                            Navigator.maybePop(context);
                            AppState.shared.unbindDevice(
                              AppState.shared.deviceMac,
                            );
                          },
                          child: const Text('Unbind'),
                        ),
                      ],
                    );
                  },
                );
              },
              isDestructiveAction: true,
              child: const Text("Unbind"),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    double? textSize = CupertinoTheme.of(context)
        .textTheme
        .navLargeTitleTextStyle
        .fontSize;

    final screenPadding = ThemeSetting.screenPadding(context);

    return CupertinoPageScaffold(
      backgroundColor: CupertinoColors.systemGroupedBackground.resolveFrom(
        context,
      ),
      child: GradationPageBackground(
        child: CustomScrollView(
          slivers: [
            CupertinoSliverNavigationBar(
              backgroundColor: CupertinoColors.systemGroupedBackground
                  .resolveFrom(context)
                  .withValues(alpha: 0.01),
              border: null,
              padding: ThemeSetting.navigationBarPadding,
              stretch: true,
              brightness: CupertinoTheme.brightnessOf(context),
              automaticBackgroundVisibility: false,
              largeTitle: const Text("Stack-chan"),
              trailing: _buildNavOverflowMenu(),
            ),
            if (_isBridgeConfigured)
              CupertinoSliverRefreshControl(
                onRefresh: _fetchBridgeStatus,
              ),
            SliverPadding(
              padding: .only(
                top: 20,
                bottom: 20 + widget.bottomSafeArea,
                left: screenPadding.left + 20,
                right: screenPadding.right + 20,
              ),
              sliver: SliverList.list(
                children: [
                  if (_isBridgeConfigured)
                    _buildPairedBridgeCard()
                  else
                    Row(
                      children: [
                        Image.asset("assets/image1.png", width: 100, height: 100),
                        const Spacer(),
                        Obx(() {
                          if (AppState.shared.devices.isEmpty) {
                            return CupertinoButton(
                              color: CupertinoColors.secondarySystemFill
                                  .resolveFrom(context),
                              pressedOpacity: 1,
                              borderRadius: .circular(
                                ThemeSetting.mediumCardRadius,
                              ),
                              onPressed: () {
                                AppState.shared.showBindingDevice(context);
                              },
                              child: Row(
                                mainAxisSize: .min,
                                spacing: 5,
                                children: [
                                  const Icon(CupertinoIcons.add, size: 18),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 180,
                                    ),
                                    child: const Text(
                                      "Add a new StackChan",
                                      maxLines: 2,
                                      overflow: .visible,
                                      style: TextStyle(
                                        fontSize: 17,
                                        fontWeight: .bold,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          } else {
                            final list = AppState.shared.devices
                                .map(
                                  (value) => CupertinoMenuItem(
                                    leading: Image.asset(
                                      "assets/image1.png",
                                      width: 20,
                                      height: 20,
                                    ),
                                    trailing:
                                        value.mac == AppState.shared.deviceMac
                                        ? const Icon(CupertinoIcons.check_mark)
                                        : null,
                                    onPressed: () {
                                      if (value.mac !=
                                          AppState.shared.deviceInfo.value?.mac) {
                                        AppState.shared.switchDevice(value);
                                      }
                                    },
                                    child: Text(value.getDisplayName()),
                                  ),
                                )
                                .toList();
                            list.add(
                              CupertinoMenuItem(
                                leading: const Icon(CupertinoIcons.add),
                                onPressed: () {
                                  AppState.shared.showBindingDevice(context);
                                },
                                child: const Text("Add a new StackChan"),
                              ),
                            );
                            return CupertinoMenuAnchor(
                              constraints: const BoxConstraints.tightFor(
                                width: 240,
                              ),
                              consumeOutsideTaps: true,
                              overlayPadding: MediaQuery.viewPaddingOf(context),
                              menuChildren: list,
                              builder: (context, controller, child) {
                                return CupertinoButton(
                                  color: CupertinoColors.secondarySystemFill
                                      .resolveFrom(context),
                                  onLongPress: () {
                                    showUnbindingPopup();
                                  },
                                  pressedOpacity: 1,
                                  onPressed: () {
                                    if (controller.isOpen) {
                                      controller.close();
                                    } else {
                                      controller.open();
                                    }
                                  },
                                  borderRadius: .circular(
                                    ThemeSetting.mediumCardRadius,
                                  ),
                                  child: Row(
                                    mainAxisSize: .min,
                                    spacing: 5,
                                    children: [
                                      if (AppState.shared.devices.length > 1)
                                        const Icon(
                                          CupertinoIcons.chevron_down,
                                          size: 25,
                                        ),
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 150,
                                        ),
                                        child: Text(
                                          AppState.shared.deviceInfo.value
                                                  ?.getDisplayName() ??
                                              "",
                                          style: const TextStyle(
                                            fontSize: 18,
                                            fontWeight: .bold,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            );
                          }
                        }),
                      ],
                    ),
                  const SizedBox(height: 20),

                  // if (kDebugMode) ...[
                  //   CupertinoButton.filled(
                  //     borderRadius: .circular(ThemeSetting.mediumCardRadius),
                  //     onPressed: _copyCurrentLogs,
                  //     child: const Text("out lops"),
                  //   ),
                  //   const SizedBox(height: 20),
                  // ],
                  CupertinoButton(
                    padding: const .all(20),
                    borderRadius: .circular(ThemeSetting.mediumCardRadius),
                    color: CustomColors.ff659c,
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: Image.asset(
                            "assets/avatar_icon.png",
                            width: 44,
                            height: 44,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          "AVATAR",
                          textScaler: .noScaling,
                          style: TextStyle(
                            fontSize: textSize,
                            fontWeight: .bold,
                            color: CupertinoColors.systemBackground.resolveFrom(
                              context,
                            ),
                          ),
                        ),
                      ],
                    ),
                    onPressed: () {
                      if (AppState.shared.deviceMac.isEmpty) {
                        // Prompt the user to bind a device first.
                        AppState.shared.showBindingDevice(context);
                      } else {
                        Navigator.of(context, rootNavigator: true).push(
                          CupertinoPageRoute(
                            builder: (context) {
                              return Avatar(
                                deviceMac: AppState.shared.deviceMac,
                              );
                            },
                          ),
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 20),
                  CupertinoButton(
                    borderRadius: .circular(ThemeSetting.mediumCardRadius),
                    color: CupertinoColors.label
                        .resolveFrom(context)
                        .withValues(alpha: 0.8),
                    padding: const .all(20),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: SvgPicture.asset(
                            "assets/video.svg",
                            colorFilter: .mode(
                              CupertinoColors.systemBackground.resolveFrom(
                                context,
                              ),
                              .srcIn,
                            ),
                            width: 44,
                            height: 44,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          "CAMERA",
                          textAlign: .end,
                          textScaler: .noScaling,
                          style: TextStyle(
                            fontSize: textSize,
                            fontWeight: .bold,
                            color: CupertinoColors.systemBackground.resolveFrom(
                              context,
                            ),
                          ),
                        ),
                      ],
                    ),
                    onPressed: () {
                      if (AppState.shared.deviceMac.isEmpty) {
                        // Prompt the user to bind a device first.
                        AppState.shared.showBindingDevice(context);
                      } else {
                        Navigator.of(context, rootNavigator: true).push(
                          CupertinoPageRoute(
                            builder: (context) {
                              return const MonitoringCamera();
                            },
                          ),
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 20),
                  CupertinoButton(
                    borderRadius: .circular(ThemeSetting.mediumCardRadius),
                    color: CupertinoColors.inactiveGray
                        .resolveFrom(context)
                        .withValues(alpha: 0.5),
                    padding: const .all(20),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: SvgPicture.asset(
                            "assets/arrow.up.and.down.and.arrow.left.and.right.svg",
                            colorFilter: .mode(
                              CupertinoColors.label.resolveFrom(context),
                              .srcIn,
                            ),
                            width: 44,
                            height: 44,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          "MOTION",
                          textScaler: .noScaling,
                          style: TextStyle(
                            fontSize: textSize,
                            fontWeight: .bold,
                            color: CupertinoColors.label.resolveFrom(context),
                          ),
                        ),
                      ],
                    ),
                    onPressed: () {
                      if (AppState.shared.deviceMac.isEmpty) {
                        // Prompt the user to bind a device first.
                        AppState.shared.showBindingDevice(context);
                      } else {
                        showCustomCupertinoSheet(
                          context: context,
                          scrollableBuilder: (context, scrollController) {
                            return Motion(scrollController: scrollController);
                          },
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 20),
                  CupertinoButton(
                    borderRadius: .circular(ThemeSetting.mediumCardRadius),
                    padding: const .all(20),
                    color: const Color(0xFFB77BFF),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: Image.asset("assets/dance_stackchan.png"),
                        ),
                        const Spacer(),
                        Text(
                          "DANCE",
                          textScaler: .noScaling,
                          style: TextStyle(
                            fontSize: textSize,
                            fontWeight: .bold,
                            color: CupertinoColors.systemBackground.resolveFrom(
                              context,
                            ),
                          ),
                        ),
                      ],
                    ),
                    onPressed: () {
                      if (AppState.shared.deviceMac.isEmpty) {
                        // Prompt the user to bind a device first.
                        AppState.shared.showBindingDevice(context);
                      } else {
                        Navigator.push(
                          context,
                          CupertinoPageRoute(
                            builder: (context) {
                              return const DanceListPage();
                            },
                          ),
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 20),
                  // CupertinoButton(
                  //   padding: .zero,
                  //   child: ClipRSuperellipse(
                  //     borderRadius: .circular(35),
                  //     clipBehavior: .antiAliasWithSaveLayer,
                  //     child: Container(
                  //       color: CupertinoColors.systemBlue.resolveFrom(context),
                  //       padding: .only(
                  //         left: 20,
                  //         right: 20,
                  //         top: 20,
                  //         bottom: 20,
                  //       ),
                  //       child: Row(
                  //         children: [
                  //           SizedBox(
                  //             width: 44,
                  //             height: 44,
                  //             child: SvgPicture.asset(
                  //               "assets/pano.svg",
                  //               colorFilter: .mode(
                  //                 CupertinoColors.systemBackground.resolveFrom(
                  //                   context,
                  //                 ),
                  //                 .srcIn,
                  //               ),
                  //               width: 44,
                  //               height: 44,
                  //             ),
                  //           ),
                  //           Spacer(),
                  //           Text(
                  //             "PANO",
                  //             textScaler: .noScaling,
                  //             style: TextStyle(
                  //               fontSize: textSize,
                  //               fontWeight: .bold,
                  //               color: CupertinoColors.systemBackground
                  //                   .resolveFrom(context),
                  //             ),
                  //           ),
                  //         ],
                  //       ),
                  //     ),
                  //   ),
                  //   onPressed: () {
                  //     if (AppState.shared.deviceMac.isEmpty) {
                  //       // showBindPopup
                  //       AppState.shared.showBindingDevice(context);
                  //     } else {
                  //       Navigator.of(context, rootNavigator: true).push(
                  //         CupertinoPageRoute(
                  //           builder: (context) {
                  //             return PanoPage();
                  //           },
                  //         ),
                  //       );
                  //     }
                  //   },
                  // ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
