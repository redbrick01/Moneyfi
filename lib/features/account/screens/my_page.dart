import 'package:intl/intl.dart';
import 'package:moneyfy/features/account/screens/summary_export_page.dart';
import 'package:moneyfy/features/sync/services/sync_preview.dart';
import 'package:moneyfy/features/account/widgets/app_update_setting.dart';
import 'package:moneyfy/features/account/widgets/monthly_pivot_setting.dart';
import 'package:moneyfy/utils/monthly_pivot.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:moneyfy/components/buttons/app_buttons.dart';
import 'package:moneyfy/components/cards/status_card.dart';
import 'package:moneyfy/components/feedback/app_snackbar.dart';
import 'package:moneyfy/components/icons/app_avatar.dart';
import 'package:moneyfy/components/icons/app_icon.dart';
import 'package:moneyfy/components/rows/settings_action_row.dart';
import 'package:moneyfy/components/section_card.dart';
import 'package:moneyfy/components/separators/app_divider.dart';
import 'package:moneyfy/design_system/spec.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/navigation/moneyfy_navigation.dart';
import 'package:moneyfy/features/auth/services/auth_service.dart';
import 'package:moneyfy/features/auth/services/app_data_lifecycle_service.dart';
import 'package:moneyfy/features/analysis/services/gpt_db_summary_builder.dart';
import 'package:moneyfy/features/portfolio/services/market_data_service.dart';
import 'package:moneyfy/features/portfolio/screens/closed_assets_page.dart';
import 'package:moneyfy/features/sync/services/sync_service.dart';
import 'package:moneyfy/ui_scaffold/app_page_scaffold.dart';
import 'package:moneyfy/utils/input_validators.dart';

class MyPage extends StatelessWidget {
  const MyPage({
    super.key,
    this.scrollController,
    this.isActive = true,
    this.onAssetLifecycleChanged,
  });

  final ScrollController? scrollController;
  final bool isActive;
  final VoidCallback? onAssetLifecycleChanged;

  @override
  Widget build(BuildContext context) {
    return AppPageScaffold(
      title: '내 정보',
      hasFloatingNavInset: true,
      scrollController: scrollController,
      body: _MyPageBody(
        isActive: isActive,
        onAssetLifecycleChanged: onAssetLifecycleChanged,
      ),
    );
  }
}

class _MyPageBody extends StatelessWidget {
  const _MyPageBody({
    required this.isActive,
    required this.onAssetLifecycleChanged,
  });

  final bool isActive;
  final VoidCallback? onAssetLifecycleChanged;

  @override
  Widget build(BuildContext context) {
    final updateSetting = AppUpdateSetting(isActive: isActive);
    if (!AuthService.isConfigured) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StatusCard(
            icon: AppIconName.settings,
            title: '기기 내 저장만 지원',
            description: '앱 삭제 시 데이터 유실 가능',
            iconBackgroundColor: context.colors.primaryContainer,
            iconColor: context.colors.primary,
          ),
          SizedBox(height: context.spacing.sectionGap),
          updateSetting,
        ],
      );
    }

    return StreamBuilder<AuthState>(
      stream: AuthService.authStateChanges,
      builder: (context, snapshot) {
        final user = AuthService.currentUser;
        if (user == null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _LoggedOutView(),
              SizedBox(height: context.spacing.sectionGap),
              updateSetting,
            ],
          );
        }
        return _LoggedInView(
          key: ValueKey(user.id),
          user: user,
          isActive: isActive,
          onAssetLifecycleChanged: onAssetLifecycleChanged,
        );
      },
    );
  }
}

class _LoggedOutView extends StatefulWidget {
  const _LoggedOutView();

  @override
  State<_LoggedOutView> createState() => _LoggedOutViewState();
}

class _LoggedOutViewState extends State<_LoggedOutView> {
  final _loginButtonKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final buttonContext = _loginButtonKey.currentContext;
      if (buttonContext == null) return;
      Scrollable.ensureVisible(buttonContext, alignment: 0.5);
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cardWidth = context.cardWidths.apply(
          constraints.maxWidth,
          level: 1,
        );
        return Align(
          alignment: Alignment.center,
          child: SizedBox(
            width: cardWidth,
            child: Container(
              decoration: BoxDecoration(
                color: context.surfaces.surfaceRaised,
                borderRadius: BorderRadius.circular(
                  VisualSpec.surface.radiusCard,
                ),
                boxShadow: context.shadows.level3,
              ),
              padding: EdgeInsets.all(context.cardPadding()),
              child: SectionCard(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 188),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        AppIcon(
                          AppIconName.person,
                          size: VisualSpec.icon.iconSizeLarge,
                          color: Theme.of(context).colorScheme.onSurfaceVariant
                              .withValues(alpha: 0.66),
                        ),
                        SizedBox(height: context.spacing.sm),
                        Text(
                          '로그인이 필요해요',
                          textAlign: TextAlign.center,
                          style: context.typography.cardTitle.copyWith(
                            fontWeight: AppFontWeights.semibold,
                          ),
                        ),
                        SizedBox(height: context.spacing.xs),
                        Text(
                          '로그인 후 기기 간 동기화',
                          textAlign: TextAlign.center,
                          style: context.typography.meta,
                        ),
                        SizedBox(height: context.spacing.sectionGap),
                        AppPrimaryButton(
                          key: _loginButtonKey,
                          label: '로그인',
                          expand: true,
                          onPressed: context.openLogin,
                        ),
                        SizedBox(height: context.spacing.xs),
                        AppGhostButton(
                          label: '회원가입',
                          expand: true,
                          onPressed: context.openSignup,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _LoggedInView extends StatefulWidget {
  const _LoggedInView({
    super.key,
    required this.user,
    required this.isActive,
    required this.onAssetLifecycleChanged,
  });

  final User user;
  final bool isActive;
  final VoidCallback? onAssetLifecycleChanged;

  @override
  State<_LoggedInView> createState() => _LoggedInViewState();
}

class _LoggedInViewState extends State<_LoggedInView> {
  bool _isPullingCoreData = false;
  bool _isCopyingDbSummary = false;
  bool _pullFailed = false;
  String? _syncMessage;
  String _syncMeta = '동기화 상태 확인 중…';
  int _statusRequest = 0;
  bool get _sameUser => AuthService.currentUser?.id == widget.user.id;

  @override
  void initState() {
    super.initState();
    SyncService.instance.statusRevision.addListener(_refreshStatus);
    _refreshStatus();
  }

  @override
  void didUpdateWidget(_LoggedInView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) _refreshStatus();
  }

  @override
  void dispose() {
    SyncService.instance.statusRevision.removeListener(_refreshStatus);
    super.dispose();
  }

  Future<void> _refreshStatus() async {
    if (!widget.isActive) return;
    final request = ++_statusRequest;
    final userId = widget.user.id;
    final db = AppDatabase.instance;
    String meta;
    try {
      final last = await SyncService.instance.lastConfirmation(userId);
      final pending = await db.transaction(() async {
        final owner = await db.localDataOwner();
        if (owner != null && owner != userId) return '이전 계정의 데이터가 기기에 있어요.';
        final counts = await readPendingCounts(db);
        return '전송 대기 ${counts.total}건 (거래 ${counts.transactions}건 포함)'
            '${owner == null && counts.total > 0 ? ' · 계정 연결 필요' : ''}';
      });
      final stamp = last == null
          ? '기록 없음'
          : DateFormat('yyyy-MM-dd HH:mm').format(last.toLocal());
      meta = '마지막 서버 확인 $stamp\n$pending';
    } catch (_) {
      meta = '동기화 상태를 확인하지 못했어요.';
    }
    if (mounted && _sameUser && request == _statusRequest) {
      setState(() => _syncMeta = meta);
    }
  }

  Future<bool> _confirmSyncAction({
    required String title,
    required String content,
    required String confirmLabel,
    bool isDestructive = false,
  }) async {
    final userId = widget.user.id;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => StreamBuilder(
        stream: AuthService.authStateChanges,
        builder: (context, _) {
          final active = AuthService.currentUser?.id == userId;
          return AlertDialog(
            scrollable: true,
            title: Text(title),
            content: Text(active ? content : CorePullFailure.session.message),
            actions: [
              AppGhostButton(
                expand: false,
                onPressed: () => Navigator.of(context).pop(false),
                label: '취소',
              ),
              if (active && isDestructive)
                AppDestructiveButton(
                  expand: false,
                  onPressed: () => Navigator.of(context).pop(true),
                  label: confirmLabel,
                )
              else if (active)
                AppPrimaryButton(
                  expand: false,
                  onPressed: () => Navigator.of(context).pop(true),
                  label: confirmLabel,
                ),
            ],
          );
        },
      ),
    );
    return approved == true;
  }

  Future<void> _confirmAndHandleCorePull() async {
    if (!mounted || _isPullingCoreData || !_sameUser) return;
    setState(() {
      _isPullingCoreData = true;
      _pullFailed = false;
      _syncMessage = '전송 내역 확인 중';
    });
    try {
      final user = widget.user;
      final preview = await SyncService.instance.previewManualSync(user.id);
      if (!mounted || !_sameUser) return;
      final approved = await _confirmSyncAction(
        title: '동기화 미리보기',
        content: preview.describe(
          [
            user.email,
            user.phone,
            user.id,
          ].whereType<String>().firstWhere((value) => value.trim().isNotEmpty),
        ),
        confirmLabel: preview.local.hasReviews
            ? '일지 복사 후 동기화'
            : preview.adopt
            ? '연결하고 동기화'
            : '동기화 시작',
        isDestructive: preview.replace,
      );
      if (!mounted || !approved || !_sameUser) {
        if (mounted) setState(() => _syncMessage = null);
        return;
      }
      if (preview.local.hasReviews) {
        final backup = await AppDatabase.instance.exportReviewBackup(null);
        if (!mounted || !_sameUser || backup != preview.local.ownerlessBackup) {
          throw CorePullFailure.changed;
        }
        await Clipboard.setData(ClipboardData(text: backup));
        if (!mounted || !_sameUser) return;
        AppSnackBar.showInfo(context, '복사한 일지 백업을 개인 파일에 저장해 주세요.');
      }
      await _handleCorePull(preview);
    } catch (error) {
      if (!mounted || !_sameUser) return;
      setState(() {
        _pullFailed = true;
        _syncMessage = error is CorePullFailure
            ? error.detail
            : '동기화를 진행하지 못했어요. 연결 상태를 확인하고 다시 시도해 주세요.';
      });
    } finally {
      if (mounted) {
        setState(() => _isPullingCoreData = false);
        _refreshStatus();
      }
    }
  }

  Future<void> _handleCorePull(SyncPreview preview) async {
    setState(() => _syncMessage = '동기화 중');
    final failure = await SyncService.instance
        .pullRemoteCoreDataWithDiagnostics(
          reason: 'my_page_pull_remote_core',
          preview: preview,
        );
    if (!mounted || !_sameUser) return;
    final success = failure == null;
    final snapshotCount = success && preview.switchAccount
        ? await SyncService.instance.pullRemoteSnapshots(
            reason: 'my_page_account_switch',
          )
        : 0;
    if (!mounted || !_sameUser) return;
    setState(() {
      _pullFailed = !success;
      _syncMessage = success ? null : failure.detail;
    });

    if (success) {
      AppDataLifecycleService.completeReplacement(
        refreshReason: 'manual_core_pull',
      );
      if (snapshotCount < 0) {
        AppSnackBar.showInfo(
          context,
          '자산은 적용됐지만 과거 스냅샷은 가져오지 못했습니다. 다시 시도해 주세요.',
        );
      } else {
        AppSnackBar.showSuccess(
          context,
          '동기화를 완료했어요.',
          hasFloatingNavInset: true,
        );
      }
    } else {
      AppSnackBar.showError(
        context,
        failure.detail,
        actionLabel: CopySpec.retry,
        onAction: _confirmAndHandleCorePull,
        hasFloatingNavInset: true,
      );
    }
  }

  Future<void> _openSummaryExport() async {
    if (!mounted || _isCopyingDbSummary || !_sameUser) return;
    setState(() => _isCopyingDbSummary = true);
    final db = AppDatabase.instance;
    final userId = widget.user.id;
    try {
      final payload = await db.transaction(() async {
        if (await db.localDataOwner() != userId) throw CorePullFailure.owner;
        return buildGptDbSummaryPayload(
          assets: await db.fetchAssets(),
          targetRatios: await db.fetchAssetAllocationTargets(),
          transactionDates: const [],
          snapshots: const [],
        );
      });
      if (!mounted || !_sameUser) return;
      final report = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => SummaryExportPage(userId: userId, payload: payload),
        ),
      );
      if (!mounted || report == null || !_sameUser) return;
      if (await db.localDataOwner() != userId || !mounted || !_sameUser) {
        throw CorePullFailure.changed;
      }
      await Clipboard.setData(ClipboardData(text: report));
      if (mounted && _sameUser) {
        AppSnackBar.showSuccess(
          context,
          '미리보기 내용을 복사했어요.',
          hasFloatingNavInset: true,
        );
      }
    } catch (error) {
      if (!mounted || !_sameUser) return;
      AppSnackBar.showError(
        context,
        error is CorePullFailure ? error.detail : '요약을 내보내지 못했어요. 다시 시도해 주세요.',
        hasFloatingNavInset: true,
      );
    } finally {
      if (mounted) setState(() => _isCopyingDbSummary = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final metadata = widget.user.userMetadata ?? const <String, dynamic>{};
    final displayName = (metadata['name'] as String?)?.trim();
    final resolvedName = (displayName?.isNotEmpty == true)
        ? displayName!
        : '사용자';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StatusCard(
          icon: AppIconName.sync,
          title: '데이터 동기화',
          description: _syncMessage,
          iconBackgroundColor: _pullFailed
              ? context.colors.negativeContainer
              : context.colors.primaryContainer,
          iconColor: _pullFailed
              ? context.colors.negativeOn
              : context.colors.primary,
          primaryLabel: _isPullingCoreData ? '확인 중…' : '이 기기와 동기화',
          onPrimary: _isPullingCoreData ? null : _confirmAndHandleCorePull,
          meta: _syncMeta,
        ),
        SizedBox(height: context.spacing.sectionGap),
        SectionCard(
          padding: EdgeInsets.zero,
          child: Semantics(
            button: true,
            label: '마이페이지',
            child: InkWell(
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => _AccountDetailsPage(
                    userId: widget.user.id,
                    onAssetsChanged: () {
                      if (!mounted || !_sameUser) return;
                      _refreshStatus();
                      widget.onAssetLifecycleChanged?.call();
                    },
                  ),
                ),
              ),
              child: Padding(
                padding: EdgeInsets.all(context.cardPadding()),
                child: Row(
                  children: [
                    AppAvatar(
                      child: Text(
                        resolvedName.substring(0, 1).toUpperCase(),
                        style: context.typography.cardTitle,
                      ),
                    ),
                    SizedBox(width: context.spacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            resolvedName,
                            style: context.typography.cardTitle,
                          ),
                          SizedBox(height: context.spacing.xs),
                          Text(
                            widget.user.email ?? '-',
                            style: context.typography.meta,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const AppIcon(AppIconName.chevronRight),
                  ],
                ),
              ),
            ),
          ),
        ),
        SizedBox(height: context.spacing.sectionGap),
        SectionCard(
          title: '계정 및 데이터',
          child: Column(
            children: [
              AppUpdateSetting(isActive: widget.isActive, embedded: true),
              AppDivider(),
              SettingsActionRow(
                icon: VisualSpec.icon.insights,
                title: '내보내기',
                subtitle: _isCopyingDbSummary ? '요약 준비 중' : null,
                enabled: !_isCopyingDbSummary,
                onTap: _openSummaryExport,
                trailing: _isCopyingDbSummary
                    ? _inlineProgressIndicator(context)
                    : null,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AccountDetailsPage extends StatefulWidget {
  const _AccountDetailsPage({
    required this.userId,
    required this.onAssetsChanged,
  });
  final VoidCallback onAssetsChanged;
  final String userId;

  @override
  State<_AccountDetailsPage> createState() => _AccountDetailsPageState();
}

class _AccountDetailsPageState extends State<_AccountDetailsPage> {
  bool _isUpdatingProfile = false;
  bool _isUpdatingPassword = false;
  bool _isSigningOut = false;

  Future<void> _confirmSignOut() async {
    final shouldSignOut = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('로그아웃할까요?'),
          content: const Text('동기화되지 않은 변경사항이 있을 수 있어요.'),
          actions: [
            AppGhostButton(
              expand: false,
              onPressed: () => Navigator.of(context).pop(false),
              label: '취소',
            ),
            AppDestructiveButton(
              expand: false,
              onPressed: () => Navigator.of(context).pop(true),
              label: '로그아웃',
              icon: VisualSpec.icon.logout,
            ),
          ],
        );
      },
    );

    if (shouldSignOut != true ||
        !mounted ||
        AuthService.currentUser?.id != widget.userId) {
      return;
    }

    setState(() {
      _isSigningOut = true;
    });

    try {
      await AuthService.signOut();
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
      await MarketDataService.instance.clearLocalCache();
      if (!mounted) return;
      AppSnackBar.showSuccess(context, '로그아웃 됐어요.');
    } on AuthException catch (error) {
      if (!mounted) return;
      AppSnackBar.showError(context, error.message);
    } finally {
      if (mounted) {
        setState(() {
          _isSigningOut = false;
        });
      }
    }
  }

  Future<void> _showEditNameDialog(String currentName) async {
    if (_isUpdatingProfile) return;
    var name = currentName;
    final result = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('이름 수정'),
          content: TextFormField(
            initialValue: currentName,
            onChanged: (value) => name = value,
            textInputAction: TextInputAction.done,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '이름',
              hintText: '표시할 이름을 입력하세요',
            ),
            onFieldSubmitted: (value) => Navigator.of(context).pop(value),
          ),
          actions: [
            AppGhostButton(
              expand: false,
              onPressed: () => Navigator.of(context).pop(),
              label: '취소',
            ),
            AppPrimaryButton(
              expand: false,
              onPressed: () => Navigator.of(context).pop(name),
              label: '저장',
              icon: VisualSpec.icon.check,
            ),
          ],
        );
      },
    );
    if (result == null ||
        !mounted ||
        AuthService.currentUser?.id != widget.userId) {
      return;
    }

    final validation = MoneyfyInputValidators.requiredText(
      result,
      fieldName: '이름',
    );
    if (!validation.isValid) {
      AppSnackBar.showError(
        context,
        validation.message!,
        hasFloatingNavInset: false,
      );
      return;
    }

    final nextName = validation.value!;
    if (nextName == currentName.trim()) {
      AppSnackBar.showInfo(
        context,
        '변경된 이름이 없습니다.',
        hasFloatingNavInset: false,
      );
      return;
    }

    setState(() {
      _isUpdatingProfile = true;
    });
    try {
      await AuthService.updateProfileName(nextName);
      if (!mounted) return;
      AppSnackBar.showSuccess(
        context,
        '이름을 수정했어요.',
        hasFloatingNavInset: false,
      );
    } on AuthException catch (error) {
      if (!mounted) return;
      AppSnackBar.showError(context, error.message, hasFloatingNavInset: false);
    } catch (_) {
      if (!mounted) return;
      AppSnackBar.showError(
        context,
        '이름 수정에 실패했어요. 잠시 후 다시 시도해 주세요.',
        hasFloatingNavInset: false,
      );
    } finally {
      if (mounted) {
        setState(() {
          _isUpdatingProfile = false;
        });
      }
    }
  }

  Future<void> _showChangePasswordDialog() async {
    if (_isUpdatingPassword) return;
    var password = '';
    var confirmation = '';
    final result = await showDialog<_PasswordChangeInput>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('비밀번호 변경'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                onChanged: (value) => password = value,
                obscureText: true,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: '새 비밀번호',
                  hintText: '6자 이상 입력하세요',
                ),
              ),
              SizedBox(height: context.spacing.sm),
              TextField(
                onChanged: (value) => confirmation = value,
                obscureText: true,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: '새 비밀번호 확인',
                  hintText: '한 번 더 입력하세요',
                ),
                onSubmitted: (_) => Navigator.of(context).pop(
                  _PasswordChangeInput(
                    password: password,
                    confirmPassword: confirmation,
                  ),
                ),
              ),
            ],
          ),
          actions: [
            AppGhostButton(
              expand: false,
              onPressed: () => Navigator.of(context).pop(),
              label: '취소',
            ),
            AppPrimaryButton(
              expand: false,
              onPressed: () => Navigator.of(context).pop(
                _PasswordChangeInput(
                  password: password,
                  confirmPassword: confirmation,
                ),
              ),
              label: '변경',
              icon: VisualSpec.icon.check,
            ),
          ],
        );
      },
    );
    if (result == null ||
        !mounted ||
        AuthService.currentUser?.id != widget.userId) {
      return;
    }

    final validation = validatePasswordChangeForTesting(
      result.password,
      result.confirmPassword,
    );
    if (validation != null) {
      AppSnackBar.showError(context, validation, hasFloatingNavInset: false);
      return;
    }

    setState(() {
      _isUpdatingPassword = true;
    });
    try {
      await AuthService.updatePassword(result.password);
      if (!mounted) return;
      AppSnackBar.showSuccess(
        context,
        '비밀번호를 변경했어요.',
        hasFloatingNavInset: false,
      );
    } on AuthException catch (error) {
      if (!mounted) return;
      AppSnackBar.showError(context, error.message, hasFloatingNavInset: false);
    } catch (_) {
      if (!mounted) return;
      AppSnackBar.showError(
        context,
        '비밀번호 변경에 실패했어요. 다시 로그인한 뒤 시도해 주세요.',
        hasFloatingNavInset: false,
      );
    } finally {
      if (mounted) {
        setState(() {
          _isUpdatingPassword = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('마이페이지')),
      body: StreamBuilder<AuthState>(
        stream: AuthService.authStateChanges,
        builder: (context, snapshot) {
          final user = AuthService.currentUser;
          if (user == null || user.id != widget.userId) {
            return const Center(child: Text('계정 정보를 확인할 수 없어요.'));
          }
          final name = (user.userMetadata?['name'] as String?)?.trim() ?? '';
          return ListView(
            padding: EdgeInsets.all(context.cardPadding()),
            children: [
              SectionCard(
                child: Column(
                  children: [
                    SettingsActionRow(
                      icon: VisualSpec.icon.person,
                      title: _isUpdatingProfile ? '이름 수정 중...' : '이름 수정',
                      subtitle: name.isEmpty ? '사용자' : name,
                      enabled: !_isUpdatingProfile && !_isUpdatingPassword,
                      onTap: () => _showEditNameDialog(name),
                      trailing: _isUpdatingProfile
                          ? _inlineProgressIndicator(context)
                          : null,
                    ),
                    AppDivider(),
                    MonthlyPivotSetting(
                      key: ValueKey(user.id),
                      day: MonthlyPivot.fromMetadata(user.userMetadata).day,
                      onSave: (day) async {
                        if (AuthService.currentUser?.id != user.id) return;
                        await AuthService.updateMonthlyPivotDay(day);
                      },
                    ),
                    AppDivider(),
                    SettingsActionRow(
                      icon: VisualSpec.icon.settings,
                      title: _isUpdatingPassword ? '비밀번호 변경 중...' : '비밀번호 변경',
                      enabled: !_isUpdatingPassword && !_isUpdatingProfile,
                      onTap: _showChangePasswordDialog,
                      trailing: _isUpdatingPassword
                          ? _inlineProgressIndicator(context)
                          : null,
                    ),
                    AppDivider(),
                    SettingsActionRow(
                      icon: VisualSpec.icon.inbox,
                      title: '사용 종료한 자산군',
                      enabled: !_isSigningOut,
                      onTap: () async {
                        await Navigator.of(context).push<void>(
                          MaterialPageRoute(builder: (_) => const ClosedAssetsPage()),
                        );
                        if (mounted && AuthService.currentUser?.id == widget.userId) {
                          widget.onAssetsChanged();
                        }
                      },
                    ),
                    AppDivider(),
                    SettingsActionRow(
                      icon: VisualSpec.icon.logout,
                      title: _isSigningOut ? '로그아웃 중...' : '로그아웃',
                      enabled: !_isSigningOut && !_isUpdatingProfile && !_isUpdatingPassword,
                      onTap: _confirmSignOut,
                      isDestructive: true,
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

Widget _inlineProgressIndicator(BuildContext context) {
  return SizedBox(
    width: VisualSpec.icon.progressIndicatorSize,
    height: VisualSpec.icon.progressIndicatorSize,
    child: CircularProgressIndicator(
      strokeWidth: VisualSpec.icon.progressIndicatorStroke,
    ),
  );
}

@visibleForTesting
String? validatePasswordChangeForTesting(
  String password,
  String confirmPassword,
) {
  if (password.trim().isEmpty || confirmPassword.trim().isEmpty) {
    return '새 비밀번호와 확인 값을 모두 입력해 주세요.';
  }
  if (password.length < 6) {
    return '새 비밀번호는 6자 이상이어야 합니다.';
  }
  if (password != confirmPassword) {
    return '새 비밀번호가 일치하지 않습니다.';
  }
  return null;
}

class _PasswordChangeInput {
  const _PasswordChangeInput({
    required this.password,
    required this.confirmPassword,
  });

  final String password;
  final String confirmPassword;
}
