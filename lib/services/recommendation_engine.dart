import 'package:supabase_flutter/supabase_flutter.dart';

class RecommendationEngine {
  final SupabaseClient _supabase = Supabase.instance.client;

  Future<List<dynamic>> getHybridRecommendations({
    required String userId,
    required List<dynamic> allRestaurants,
    String preferredCuisine = 'All',
  }) async {
    // 1. Fetch historical orders for Collaborative + Content-Based signals
    final allOrders = await _supabase
        .from('orders')
        .select('customer_id, restaurant_id');

    // Build user -> set of ordered restaurant_ids
    final Map<String, Set<String>> userHistory = {};
    for (final o in allOrders) {
      final cId = o['customer_id'].toString();
      final rId = o['restaurant_id'].toString();
      userHistory.putIfAbsent(cId, () => <String>{}).add(rId);
    }

    final myOrderedRests = userHistory[userId] ?? <String>{};

    // 2. Collaborative Filtering: Jaccard similarity with other customers
    final Map<String, double> cfScores = {};
    userHistory.forEach((otherUserId, otherRests) {
      if (otherUserId == userId || myOrderedRests.isEmpty) return;
      final intersection = myOrderedRests.intersection(otherRests).length;
      if (intersection > 0) {
        final union = myOrderedRests.union(otherRests).length;
        final similarity = intersection / union;
        for (final rId in otherRests) {
          if (!myOrderedRests.contains(rId)) {
            cfScores[rId] = (cfScores[rId] ?? 0.0) + similarity;
          }
        }
      }
    });

    // 3. Score every restaurant using Content-Based + Collaborative + Rating
    final List<dynamic> scored = [];
    for (final raw in allRestaurants) {
      final rest = Map<String, dynamic>.from(raw as Map);
      final rId = rest['restaurant_id'].toString();
      final menus = (rest['menus'] as List<dynamic>?) ?? [];
      final rating = (rest['rating'] as num?)?.toDouble() ?? 4.5;

      // Content-Based Score (cuisine match + menu category match)
      double cbfScore = 0.0;
      final nameAndDesc =
      '${rest['restaurant_name']} ${rest['cuisine_type'] ?? ''}'
          .toLowerCase();
      if (preferredCuisine != 'All' &&
          nameAndDesc
              .contains(preferredCuisine.toLowerCase().split(' ').first)) {
        cbfScore += 0.7;
      }
      if (menus.isNotEmpty) {
        cbfScore += 0.3;
      }

      // Normalize CF score (cap at 1.0)
      final double cfScore = (cfScores[rId] ?? 0.0).clamp(0.0, 1.0);
      final double ratingScore = (rating / 5.0).clamp(0.0, 1.0);

      final double totalScore =
          (0.50 * cbfScore) + (0.35 * cfScore) + (0.15 * ratingScore);

      rest['ai_score'] = totalScore;
      rest['ai_reason'] = cfScore > 0
          ? 'Popular with diners like you'
          : (preferredCuisine != 'All'
          ? 'Matches $preferredCuisine'
          : 'Top rated (${rating.toStringAsFixed(1)}★)');
      scored.add(rest);
    }

    scored.sort((a, b) =>
        (b['ai_score'] as double).compareTo(a['ai_score'] as double));
    return scored;
  }
}