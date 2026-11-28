import '../config/feature_flags.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/xb_subscription_localizations.dart';
import '../models/xb_subscription_status.dart';
import '../services/xb_subscription_service.dart';
import 'base_custom_modal.dart';
import 'xb_subscription_design.dart';

class XbSubscriptionModal extends BaseCustomModal {
  const XbSubscriptionModal({
    super.key,
    super.modalTag = 'XB',
    super.title = 'XaneoBenefits',
  });

  static Future<void> show({
    required BuildContext context,
  }) {
    if (!FeatureFlags.xbSubscriptionEnabled) return Future<void>.value();
    return BaseCustomModal.show(
      context: context,
      modal: const XbSubscriptionModal(),
      barrierLabel: 'XbSubscriptionModal',
    );
  }

  @override
  State<XbSubscriptionModal> createState() => _XbSubscriptionModalState();
}

class _XbSubscriptionModalState
    extends BaseCustomModalState<XbSubscriptionModal> {
  @override
  double get modalWidth => 560.0;

  @override
  double get modalHeightFactor => 0.88;

  String _selectedPlan = 'month'; // 'month' or 'year'
  bool _isLoading = true;
  bool _isProcessingAction = false;
  String? _errorMessage;
  final _receiptEmail = TextEditingController();
  String? _accountReceiptEmail;
  bool _checkingStatus = false;

  XbSubscriptionStatus? _status;
  XbCheckout? _checkout;
  bool _isCheckoutView = false;
  Timer? _checkoutPollTimer;

  final Map<String, int> _prices = {'month': 159, 'year': 999};

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  @override
  void dispose() {
    _checkoutPollTimer?.cancel();
    _receiptEmail.dispose();
    super.dispose();
  }

  Future<void> _loadStatus({bool silent = false}) async {
    if (_checkingStatus) return;
    _checkingStatus = true;
    final service = XbSubscriptionService.instance;
    try {
      final status = await service.getStatus(orderId: _checkout?.orderId);
      if (!mounted) return;
      final loadAccountEmail =
          status?.receiptEmailRequired == true &&
          status?.isActive == false &&
          status?.checkoutAvailable == true &&
          (_status?.receiptEmailRequired != true ||
              _status?.isActive == true ||
              _status?.checkoutAvailable != true);
      final accountEmail = loadAccountEmail
          ? await service.getVerifiedReceiptEmail()
          : null;
      if (!mounted) return;
      final l10n = XbSubscriptionLocalizations.of(context);
      setState(() {
        _isLoading = false;
        if (status == null) {
          if (!silent)
            _errorMessage = l10n.text('messenger.premium.paymentUnavailable');
          return;
        }
        _status = status;
        if (loadAccountEmail) _accountReceiptEmail = accountEmail;
        if (status.isActive ||
            const {
              'paid',
              'canceled',
              'refunded',
            }.contains(status.paymentStatus)) {
          _checkoutPollTimer?.cancel();
          _checkout = null;
          _isCheckoutView = false;
          _errorMessage = status.isActive
              ? null
              : l10n.text('messenger.premium.checkoutFailed');
        }
      });
    } catch (_) {
      if (!mounted) return;
      final l10n = XbSubscriptionLocalizations.of(context);
      setState(() {
        _isLoading = false;
        if (!silent)
          _errorMessage = l10n.text('messenger.premium.paymentUnavailable');
      });
    } finally {
      _checkingStatus = false;
    }
  }

  Future<void> _handleBuy() async {
    if (_isProcessingAction ||
        _status?.isActive != false ||
        _status?.checkoutAvailable != true) {
      return;
    }
    final l10n = XbSubscriptionLocalizations.of(context);
    final service = XbSubscriptionService.instance;
    setState(() {
      _isProcessingAction = true;
      _errorMessage = null;
    });
    try {
      final checkout = await service.checkout(
        _selectedPlan,
        receiptEmail: _status?.receiptEmailRequired == true
            ? (_accountReceiptEmail ?? _receiptEmail.text.trim())
            : null,
      );
      if (!mounted) return;
      setState(() {
        _checkout = checkout;
        _isCheckoutView = true;
      });
      _checkoutPollTimer?.cancel();
      _checkoutPollTimer = Timer.periodic(
        const Duration(seconds: 10),
        (_) => _loadStatus(silent: true),
      );
      if (checkout.payUrl != null &&
          !await launchUrl(
            checkout.payUrl!,
            mode: LaunchMode.externalApplication,
          ) &&
          mounted) {
        setState(
          () =>
              _errorMessage = l10n.text('messenger.premium.paymentUnavailable'),
        );
      }
      await _loadStatus(silent: true);
    } on XbCheckoutException catch (error) {
      if (!mounted) return;
      if (error.code == 'already_active') {
        await _loadStatus();
      } else {
        final key = switch (error.code) {
          'invalid_receipt_email' => 'receiptEmailError',
          'payment_in_progress' => 'checkoutPending',
          _ => 'paymentUnavailable',
        };
        setState(() {
          if (error.code == 'invalid_receipt_email') _accountReceiptEmail = null;
          _errorMessage = l10n.text('messenger.premium.$key');
        });
      }
    } catch (_) {
      if (mounted)
        setState(
          () =>
              _errorMessage = l10n.text('messenger.premium.paymentUnavailable'),
        );
    } finally {
      if (mounted) setState(() => _isProcessingAction = false);
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: xbSubscriptionTheme,
    child: Builder(builder: (context) => super.build(context)),
  );

  @override
  Widget buildContent(
    BuildContext context,
    ScrollController scrollController,
    bool isDark,
    double scale,
  ) {
    final l10n = XbSubscriptionLocalizations.of(context);
    final canChoosePlan =
        _status?.isActive == false && _status?.checkoutAvailable == true;

    return SingleChildScrollView(
      controller: scrollController,
      padding: EdgeInsets.only(top: 8 * scale, bottom: 24 * scale),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          XbSubscriptionHero(
            brand: l10n.text('messenger.premium.pill'),
            height: 186 * scale,
          ),
          SizedBox(height: 22 * scale),
          Semantics(
            header: true,
            child: Text(
              l10n.text('messenger.premium.spaceTitle'),
              style: TextStyle(
                fontSize: 28 * scale,
                fontWeight: FontWeight.w600,
                color: Colors.white,
                letterSpacing: -0.9 * scale,
                height: 1.12,
              ),
            ),
          ),
          SizedBox(height: 8 * scale),
          Text(
            l10n.text('messenger.premium.spaceLead'),
            style: TextStyle(
              fontSize: 13 * scale,
              color: xbMuted,
              height: 1.45,
            ),
          ),
          SizedBox(height: 15 * scale),
          for (final benefit in const [
            (
              Icons.cloud_upload_outlined,
              'messenger.premium.benefitUpload',
              'messenger.premium.benefitUploadSub',
            ),
            (
              Icons.emoji_emotions_outlined,
              'messenger.premium.benefitCustomReactions',
              'messenger.premium.benefitCustomReactionsSub',
            ),
            (
              Icons.code_rounded,
              'messenger.markdown.benefit',
              'messenger.markdown.benefitHint',
            ),
          ])
            Padding(
              padding: EdgeInsets.symmetric(vertical: 7 * scale),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(benefit.$1, color: Colors.white, size: 23 * scale),
                  SizedBox(width: 12 * scale),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.text(benefit.$2),
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13 * scale,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(height: 2 * scale),
                        Text(
                          l10n.text(benefit.$3),
                          style: TextStyle(
                            color: xbMuted,
                            fontSize: 12 * scale,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          SizedBox(height: 14 * scale),
          if (_isLoading)
            Semantics(
              liveRegion: true,
              child: Row(
                children: [
                  XbLoadingMark(scale: scale),
                  SizedBox(width: 10 * scale),
                  Expanded(
                    child: Text(
                      l10n.text('messenger.premium.checkoutChecking'),
                      style: TextStyle(color: xbMuted, fontSize: 12 * scale),
                    ),
                  ),
                ],
              ),
            ),
          if (_errorMessage != null) ...[
            _buildMessageBanner(
              text: _errorMessage!,
              color: const Color(0xFFF87171),
              icon: Icons.error_outline_rounded,
              isDark: isDark,
              scale: scale,
            ),
            SizedBox(height: 12 * scale),
          ],
          if (!_isLoading && _status == null)
            TextButton(
              onPressed: _loadStatus,
              child: Text(l10n.text('messenger.premium.checkStatus')),
            ),
          if (_status?.isActive == true)
            _buildActiveSubscriptionBanner(l10n, isDark, scale)
          else if (_isCheckoutView)
            _buildCheckoutSection(l10n, isDark, scale)
          else if (canChoosePlan) ...[
            _buildPlans(l10n, scale),
            SizedBox(height: 12 * scale),
            Text(
              l10n.text('messenger.premium.footnote'),
              style: TextStyle(
                color: xbMuted,
                fontSize: 11 * scale,
                height: 1.4,
              ),
            ),
            SizedBox(height: 16 * scale),
            _buildActions(l10n, isDark, scale),
          ] else if (_status != null)
            _buildMessageBanner(
              text: l10n.text('messenger.premium.paymentUnavailable'),
              color: Colors.white,
              icon: Icons.pause_circle_outline_rounded,
              isDark: isDark,
              scale: scale,
            ),
        ],
      ),
    );
  }

  Widget _buildPlans(XbSubscriptionLocalizations l10n, double scale) {
    Widget tile(String plan, {required bool yearly}) => XbPlanTile(
      title: l10n.text(
        yearly ? 'messenger.premium.planYear' : 'messenger.premium.planMonth',
      ),
      price: '${_prices[plan]} ₽',
      period: l10n.text(
        yearly
            ? 'messenger.premium.per365Days'
            : 'messenger.premium.perThirtyDays',
      ),
      note: l10n.text(
        yearly
            ? 'messenger.premium.yearSavings'
            : 'messenger.premium.oneTimePayment',
      ),
      selected: _selectedPlan == plan,
      onTap: _isProcessingAction
          ? null
          : () => setState(() => _selectedPlan = plan),
      scale: scale,
    );
    final month = tile('month', yearly: false);
    final year = tile('year', yearly: true);
    final gap = 10 * scale;
    return Semantics(
      container: true,
      label: l10n.text('messenger.premium.planChoice'),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 285 * scale ||
              MediaQuery.textScalerOf(context).scale(12 * scale) > 17 * scale) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                month,
                SizedBox(height: gap),
                year,
              ],
            );
          }
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: month),
                SizedBox(width: gap),
                Expanded(child: year),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildActiveSubscriptionBanner(
    XbSubscriptionLocalizations l10n,
    bool isDark,
    double scale,
  ) {
    final status = _status!;
    String dateStr = '';
    if (status.activeUntil != null) {
      final d = status.activeUntil!;
      dateStr =
          '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    }

    return Container(
      padding: EdgeInsets.all(14 * scale),
      decoration: BoxDecoration(
        color: xbSurface,
        borderRadius: BorderRadius.circular(12 * scale),
        border: Border.all(color: xbLine),
      ),
      child: Row(
        children: [
          Icon(
            Icons.check_circle_rounded,
            size: 20 * scale,
            color: Colors.white,
          ),
          SizedBox(width: 10 * scale),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.text('messenger.premium.menuTitle'),
                  style: TextStyle(
                    fontSize: 13 * scale,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                if (dateStr.isNotEmpty) ...[
                  SizedBox(height: 2 * scale),
                  Text(
                    l10n.text(
                      'messenger.premium.activeUntil',
                      params: {'date': dateStr},
                    ),
                    style: TextStyle(
                      fontSize: 12 * scale,
                      color: isDark ? Colors.white70 : Colors.black87,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCheckoutSection(
    XbSubscriptionLocalizations l10n,
    bool isDark,
    double scale,
  ) {
    final isPaid = _status?.isActive == true;

    return Container(
      padding: EdgeInsets.all(18 * scale),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.04)
            : const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(14 * scale),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : const Color(0xFFE5E7EB),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                l10n.text('messenger.premium.checkoutTitle'),
                style: TextStyle(
                  fontSize: 16 * scale,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
              if (_status?.checkoutMode == 'sandbox')
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: 7 * scale,
                    vertical: 2 * scale,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8 * scale),
                    border: Border.all(
                      color: Colors.amber.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    l10n.text('messenger.premium.checkoutSandboxBadge'),
                    style: TextStyle(
                      fontSize: 10 * scale,
                      fontWeight: FontWeight.w700,
                      color: Colors.amber,
                    ),
                  ),
                ),
            ],
          ),
          SizedBox(height: 8 * scale),
          Text(
            l10n.text('messenger.premium.checkoutSubtitle'),
            style: TextStyle(
              fontSize: 12 * scale,
              color: isDark ? Colors.white60 : Colors.black54,
            ),
          ),
          SizedBox(height: 16 * scale),

          // Status indicator
          Container(
            padding: EdgeInsets.all(12 * scale),
            decoration: BoxDecoration(
              color: isPaid
                  ? const Color(0xFF10B981).withValues(alpha: 0.12)
                  : (isDark
                        ? Colors.white.withValues(alpha: 0.06)
                        : Colors.black.withValues(alpha: 0.04)),
              borderRadius: BorderRadius.circular(10 * scale),
              border: Border.all(
                color: isPaid
                    ? const Color(0xFF10B981).withValues(alpha: 0.3)
                    : (isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.black.withValues(alpha: 0.06)),
              ),
            ),
            child: Row(
              children: [
                if (isPaid)
                  Icon(
                    Icons.check,
                    color: const Color(0xFF10B981),
                    size: 16 * scale,
                  )
                else
                  XbLoadingMark(scale: scale),
                SizedBox(width: 10 * scale),
                Expanded(
                  child: Text(
                    isPaid
                        ? l10n.text('messenger.premium.checkoutPaid')
                        : l10n.text('messenger.premium.checkoutPending'),
                    style: TextStyle(
                      fontSize: 12 * scale,
                      fontWeight: FontWeight.w600,
                      color: isPaid
                          ? const Color(0xFF10B981)
                          : (isDark ? Colors.white70 : Colors.black87),
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: 18 * scale),

          if (_checkout?.payUrl != null && !isPaid) ...[
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: isDark
                    ? Colors.white
                    : const Color(0xFF09090B),
                foregroundColor: isDark
                    ? const Color(0xFF09090B)
                    : Colors.white,
                padding: EdgeInsets.symmetric(vertical: 13 * scale),
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10 * scale),
                ),
              ),
              onPressed: () {
                final uri = _checkout?.payUrl;
                if (uri != null)
                  launchUrl(uri, mode: LaunchMode.externalApplication);
              },
              child: Text(
                l10n.text('messenger.premium.payNow'),
                style: TextStyle(
                  fontSize: 14 * scale,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            SizedBox(height: 8 * scale),
          ],

          OutlinedButton(
            style: OutlinedButton.styleFrom(
              padding: EdgeInsets.symmetric(vertical: 12 * scale),
              foregroundColor: isDark ? Colors.white : const Color(0xFF09090B),
              side: BorderSide(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.15)
                    : const Color(0xFFE4E4E7),
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10 * scale),
              ),
            ),
            onPressed: () => _loadStatus(),
            child: Text(
              l10n.text('messenger.premium.checkStatus'),
              style: TextStyle(
                fontSize: 13 * scale,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          SizedBox(height: 6 * scale),

          TextButton(
            onPressed: () => setState(() => _isCheckoutView = false),
            child: Text(
              l10n.text('messenger.premium.planChoice'),
              style: TextStyle(
                fontSize: 12 * scale,
                color: isDark ? Colors.white60 : Colors.black54,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActions(
    XbSubscriptionLocalizations l10n,
    bool isDark,
    double scale,
  ) {
    final buyLabel = _selectedPlan == 'year'
        ? l10n.text('messenger.premium.purchaseYear')
        : l10n.text('messenger.premium.purchaseMonth');

    final primaryBg = isDark ? Colors.white : const Color(0xFF09090B);
    final primaryFg = isDark ? const Color(0xFF09090B) : Colors.white;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.text('messenger.premium.paymentCountryNotice'),
          textAlign: TextAlign.center,
          style: const TextStyle(color: xbMuted, fontSize: 12),
        ),
        const SizedBox(height: 10),
        if (_status?.receiptEmailRequired == true &&
            _accountReceiptEmail == null)
          TextField(
            controller: _receiptEmail,
            enabled: !_isProcessingAction,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: InputDecoration(
              labelText: l10n.text('messenger.premium.receiptEmail'),
            ),
          ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: primaryBg,
            foregroundColor: primaryFg,
            disabledBackgroundColor: isDark
                ? Colors.white.withValues(alpha: 0.15)
                : Colors.black.withValues(alpha: 0.15),
            disabledForegroundColor: isDark ? Colors.white38 : Colors.black38,
            padding: EdgeInsets.symmetric(vertical: 14 * scale),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12 * scale),
            ),
          ),
          onPressed: _isProcessingAction ? null : _handleBuy,
          child: _isProcessingAction
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    XbLoadingMark(scale: scale),
                    SizedBox(width: 10 * scale),
                    Flexible(
                      child: Text(
                        l10n.text('messenger.premium.openingCheckout'),
                      ),
                    ),
                  ],
                )
              : Text(
                  buyLabel,
                  style: TextStyle(
                    fontSize: 14 * scale,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                  ),
                ),
        ),
        SizedBox(height: 4 * scale),
        TextButton(
          onPressed: () => launchUrl(
            Uri.https('xaneo.ru', '/support/').replace(fragment: 'xb-offer'),
            mode: LaunchMode.externalApplication,
          ),
          child: Text(l10n.text('messenger.premium.offerTerms')),
        ),
        Text(
          l10n.text('messenger.premium.paymentProvider'),
          textAlign: TextAlign.center,
          style: const TextStyle(color: xbMuted, fontSize: 11),
        ),
      ],
    );
  }

  Widget _buildMessageBanner({
    required String text,
    required Color color,
    required IconData icon,
    required bool isDark,
    required double scale,
  }) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 14 * scale,
        vertical: 10 * scale,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10 * scale),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18 * scale, color: color),
          SizedBox(width: 10 * scale),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12 * scale,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
