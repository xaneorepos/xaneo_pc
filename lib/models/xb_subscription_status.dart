class XbSubscriptionStatus {
  const XbSubscriptionStatus({
    required this.active,
    required this.checkoutAvailable,
    required this.receiptEmailRequired,
    required this.maxFileSize,
    this.activeUntil,
    this.checkoutMode,
    this.paymentStatus,
  });

  final bool active;
  final bool checkoutAvailable;
  final bool receiptEmailRequired;
  final int maxFileSize;
  final DateTime? activeUntil;
  final String? checkoutMode;
  final String? paymentStatus;

  bool get isActive => active && activeUntil?.isAfter(DateTime.now()) == true;

  factory XbSubscriptionStatus.fromJson(Map<String, dynamic> json) {
    return XbSubscriptionStatus(
      active: json['is_active'] == true,
      checkoutAvailable: json['checkout_available'] == true,
      receiptEmailRequired: json['receipt_email_required'] == true,
      maxFileSize: json['max_file_size'] as int? ?? 4 * 1024 * 1024 * 1024,
      activeUntil: DateTime.tryParse(
        json['active_until']?.toString() ?? '',
      )?.toLocal(),
      checkoutMode: json['checkout_mode'] as String?,
      paymentStatus: json['payment_status'] as String?,
    );
  }
}

class XbCheckout {
  const XbCheckout(this.orderId, this.payUrl);

  final String orderId;
  final Uri? payUrl;

  factory XbCheckout.fromJson(Map<String, dynamic> json) {
    final id = json['order_id'] as String;
    if (!RegExp(r'^xb_[a-f0-9]{32}$').hasMatch(id)) {
      throw const FormatException('Invalid checkout order');
    }
    final rawUrl = json['pay_url'] as String?;
    final url = rawUrl == null ? null : Uri.parse(rawUrl);
    if (url != null &&
        (url.scheme != 'https' ||
            url.userInfo.isNotEmpty ||
            url.port != 443 ||
            !const {
              'yoomoney.ru',
              'yookassa.ru',
              'www.yookassa.ru',
            }.contains(url.host))) {
      throw const FormatException('Invalid payment URL');
    }
    return XbCheckout(id, url);
  }
}

class XbCheckoutException implements Exception {
  const XbCheckoutException(this.code);

  final String code;
}
