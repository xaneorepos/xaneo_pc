import '../models/xb_subscription_status.dart';
import 'api_service.dart';

class XbSubscriptionService {
  static final XbSubscriptionService instance = XbSubscriptionService._();
  XbSubscriptionService._();

  final ApiService _api = ApiService();

  Future<XbSubscriptionStatus?> getStatus({String? orderId}) async {
    final response = await _api.getXbSubscriptionStatus(orderId: orderId);
    return response.success && response.data != null
        ? XbSubscriptionStatus.fromJson(response.data!)
        : null;
  }

  Future<String?> getVerifiedReceiptEmail() async {
    final profile = await _api.getProfile();
    if (!profile.success || profile.data?['email_verified'] != true)
      return null;
    final email = profile.data?['email'];
    return email is String && email.trim().isNotEmpty ? email.trim() : null;
  }

  Future<XbCheckout> checkout(String plan, {String? receiptEmail}) async {
    final response = await _api.createXbSubscriptionCheckout(
      plan,
      receiptEmail: receiptEmail,
    );
    if (!response.success || response.data == null) {
      throw XbCheckoutException(
        response.data?['error']?.toString() ?? 'checkout_unavailable',
      );
    }
    return XbCheckout.fromJson(response.data!);
  }
}
