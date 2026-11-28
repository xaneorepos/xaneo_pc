import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../providers/theme_provider.dart';
import '../services/account_service.dart';
import 'xb_display_name.dart';
import '../services/api_service.dart';
import 'account_avatar.dart';
import 'base_custom_modal.dart';
import 'custom_toast.dart';

class AccountSwitcherModal extends BaseCustomModal {
  const AccountSwitcherModal({
    super.key,
    required this.accounts,
    this.activeUserId,
    this.onAdd,
    this.onRemove,
  });

  final List<AccountInfo> accounts;
  final int? activeUserId;
  final VoidCallback? onAdd;
  final Future<void> Function(AccountInfo)? onRemove;

  static Future<AccountInfo?> show({
    required BuildContext context,
    required List<AccountInfo> accounts,
    int? activeUserId,
    VoidCallback? onAdd,
    Future<void> Function(AccountInfo)? onRemove,
  }) {
    return BaseCustomModal.show<AccountInfo>(
      context: context,
      barrierLabel: AppLocalizations.of(context)!.accountsTitle,
      modal: AccountSwitcherModal(
        accounts: accounts,
        activeUserId: activeUserId,
        onAdd: onAdd,
        onRemove: onRemove,
      ),
    );
  }

  @override
  State<AccountSwitcherModal> createState() => _AccountSwitcherModalState();
}

class _AccountSwitcherModalState
    extends BaseCustomModalState<AccountSwitcherModal> {
  late final List<AccountInfo> _accounts = List.of(widget.accounts);
  final Set<int> _removing = {};

  @override
  double get modalWidth => 340;

  @override
  double get modalHeightFactor => .75;

  Future<void> _removeAccount(AccountInfo account) async {
    if (_removing.contains(account.userId)) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _removing.add(account.userId));
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(l10n.deleteAccount),
          content: Text('@${account.username}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(l10n.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(l10n.delete),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await widget.onRemove!(account);
      if (mounted) setState(() => _accounts.remove(account));
    } catch (_) {
      if (mounted)
        CustomToast.show(context, l10n.serverError, type: ToastType.error);
    } finally {
      if (mounted) setState(() => _removing.remove(account.userId));
    }
  }

  @override
  Widget buildContent(
    BuildContext context,
    ScrollController scrollController,
    bool isDark,
    double scale,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final muted =
        context.xnxColor('text-muted') ??
        (isDark ? Colors.white38 : Colors.black38);
    return Material(
      type: MaterialType.transparency,
      child: SingleChildScrollView(
        controller: scrollController,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.accountsTitle,
              style: TextStyle(
                fontSize: 10 * scale,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.5 * scale,
                color: muted,
              ),
            ),
            SizedBox(height: 12 * scale),
            for (final account in _accounts)
              _buildAccount(account, isDark, muted, scale),
            if (widget.onAdd != null) ...[
              SizedBox(height: 12 * scale),
              if (_accounts.length < AccountService.maxAccounts)
                SizedBox(
                  height: 36 * scale,
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onAdd!();
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isDark ? Colors.white : Colors.black,
                      foregroundColor: isDark ? Colors.black : Colors.white,
                      elevation: 0,
                      padding: EdgeInsets.zero,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6 * scale),
                      ),
                    ),
                    child: Text(
                      l10n.addAccount,
                      style: TextStyle(fontSize: 12 * scale),
                    ),
                  ),
                )
              else
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 12 * scale),
                  child: Text(
                    l10n.accountLimitNotice,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: muted, fontSize: 11 * scale),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildAccount(
    AccountInfo account,
    bool isDark,
    Color muted,
    double scale,
  ) {
    final active = account.userId == widget.activeUserId;
    final firstName = account.firstName?.trim() ?? '';
    final name = firstName.isEmpty ? account.username : firstName;
    final color =
        context.xnxColor('text-secondary') ??
        (isDark ? Colors.white70 : Colors.black87);
    final border = BorderRadius.circular(8 * scale);

    return Padding(
      padding: EdgeInsets.symmetric(vertical: 2 * scale),
      child: Ink(
        decoration: BoxDecoration(
          color: active
              ? (isDark ? Colors.white : Colors.black).withValues(alpha: .04)
              : null,
          borderRadius: border,
        ),
        child: InkWell(
          onTap: active || _removing.contains(account.userId)
              ? null
              : () => Navigator.of(context).pop(account),
          borderRadius: border,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 10 * scale,
              vertical: 8 * scale,
            ),
            child: Row(
              children: [
                AccountAvatar(
                  name: name,
                  diameter: 32 * scale,
                  isDark: isDark,
                  avatarUrl: account.avatarUrl,
                  avatarGradient: account.avatarGradient,
                ),
                SizedBox(width: 10 * scale),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      XbDisplayName(
                        name,
                        dio: ApiService().dio,
                        person: {'id': account.userId, 'name_emojis': account.nameEmojis},
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: color,
                          fontSize: 13 * scale,
                          fontWeight: active
                              ? FontWeight.w500
                              : FontWeight.w400,
                        ),
                      ),
                      if (firstName.isNotEmpty) ...[
                        SizedBox(height: scale),
                        Text(
                          '@${account.username}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: muted,
                            fontSize: 10.5 * scale,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (active)
                  Icon(Icons.check_rounded, size: 14 * scale, color: color)
                else if (widget.onRemove != null)
                  Tooltip(
                    message: AppLocalizations.of(context)!.deleteAccount,
                    child: InkWell(
                      onTap: () => _removeAccount(account),
                      borderRadius: border,
                      child: Padding(
                        padding: EdgeInsets.all(4 * scale),
                        child: Icon(
                          Icons.close_rounded,
                          size: 14 * scale,
                          color: muted,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
