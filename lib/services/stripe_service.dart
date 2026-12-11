import 'package:flutter/material.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class StripeService {
  static Future<bool> payWithStripeSheet({
    required double amountInRM,
    required String customerName,
    required String customerEmail,
  }) async {
    try {
      // 1. Call Supabase Edge Function to create a PaymentIntent with customer info
      final response = await Supabase.instance.client.functions.invoke(
        'create-payment-intent',
        body: {
          'amount': amountInRM,
          'currency': 'myr',
          'customerName': customerName,
          'customerEmail': customerEmail,
          'description': 'Snackzy Order by $customerName ($customerEmail)',
        },
      );

      final data = response.data;
      final clientSecret =
      (data is Map) ? data['clientSecret'] as String? : null;

      if (clientSecret == null || clientSecret.isEmpty) {
        throw Exception('Could not initialize Stripe payment session.');
      }

      // 2. Initialize Stripe PaymentSheet with pre-filled customer name & email
      await Stripe.instance.initPaymentSheet(
        paymentSheetParameters: SetupPaymentSheetParameters(
          paymentIntentClientSecret: clientSecret,
          merchantDisplayName: 'Snackzy Food Delivery',
          billingDetails: BillingDetails(
            name: customerName,
            email: customerEmail,
          ),
          billingDetailsCollectionConfiguration:
          const BillingDetailsCollectionConfiguration(
            name: CollectionMode.always,
            email: CollectionMode.always,
          ),
        ),
      );

      // 3. Present the Stripe PaymentSheet to the customer
      await Stripe.instance.presentPaymentSheet();
      return true;
    } on StripeException catch (e) {
      if (e.error.code == FailureCode.Canceled) {
        return false; // Customer closed the sheet without paying
      }
      throw Exception(e.error.localizedMessage ?? 'Stripe payment failed');
    }
  }
}