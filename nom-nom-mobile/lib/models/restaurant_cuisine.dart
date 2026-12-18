import 'restaurant.dart';

class RestaurantCuisine {
  const RestaurantCuisine({
    required this.id,
    required this.label,
    required this.emoji,
  });

  final String id;
  final String label;
  final String emoji;
}

class RestaurantCuisineClassifier {
  static const local = RestaurantCuisine(
    id: 'local_food',
    label: 'Local Food',
    emoji: '🇲🇾',
  );
  static const japanese = RestaurantCuisine(
    id: 'japanese',
    label: 'Japanese',
    emoji: '🍣',
  );
  static const chinese = RestaurantCuisine(
    id: 'chinese',
    label: 'Chinese',
    emoji: '🥡',
  );
  static const indian = RestaurantCuisine(
    id: 'indian',
    label: 'Indian',
    emoji: '🍛',
  );
  static const korean = RestaurantCuisine(
    id: 'korean',
    label: 'Korean',
    emoji: '🍲',
  );
  static const thai = RestaurantCuisine(id: 'thai', label: 'Thai', emoji: '🍜');
  static const vietnamese = RestaurantCuisine(
    id: 'vietnamese',
    label: 'Vietnamese',
    emoji: '🍜',
  );
  static const indonesian = RestaurantCuisine(
    id: 'indonesian',
    label: 'Indonesian',
    emoji: '🍢',
  );
  static const italian = RestaurantCuisine(
    id: 'italian',
    label: 'Italian',
    emoji: '🍝',
  );
  static const mexican = RestaurantCuisine(
    id: 'mexican',
    label: 'Mexican',
    emoji: '🌮',
  );
  static const middleEastern = RestaurantCuisine(
    id: 'middle_eastern',
    label: 'Middle Eastern',
    emoji: '🧆',
  );
  static const cafeDessert = RestaurantCuisine(
    id: 'cafe_dessert',
    label: 'Cafe & Dessert',
    emoji: '🍰',
  );
  static const western = RestaurantCuisine(
    id: 'western',
    label: 'Western',
    emoji: '🍔',
  );
  static const generic = RestaurantCuisine(
    id: 'restaurant',
    label: 'Restaurant',
    emoji: '🍽️',
  );

  static const preferenceCuisines = [
    local,
    chinese,
    indian,
    japanese,
    korean,
    thai,
    western,
    indonesian,
    vietnamese,
    italian,
    mexican,
    middleEastern,
    cafeDessert,
  ];

  /// The label for a restaurant, led by Google's main type.
  ///
  /// A place tagged both Japanese and Malaysian is labelled by whichever Google
  /// calls its main type. Display only: match scores, cuisine filters and
  /// eligibility are decided by the backend.
  static RestaurantCuisine classify(Restaurant restaurant) {
    final mainType = restaurant.primaryType;
    if (mainType != null) {
      for (final rule in _typeRules) {
        if (rule.matches(mainType)) return rule.cuisine;
      }
    }
    return classifyByAnyType(restaurant);
  }

  /// Gives every listed type equal weight, in the order of the rules below.
  /// Favourites groups saved places this way.
  static RestaurantCuisine classifyByAnyType(Restaurant restaurant) {
    final types = <String>{
      if (restaurant.primaryType != null) restaurant.primaryType!,
      ...restaurant.types,
    };

    for (final rule in _typeRules) {
      if (types.any(rule.matches)) return rule.cuisine;
    }

    final normalizedName = restaurant.name.toLowerCase();
    for (final rule in _nameRules) {
      if (rule.keywords.any(normalizedName.contains)) return rule.cuisine;
    }

    return generic;
  }

  static final _typeRules = <_TypeRule>[
    _TypeRule(local, const ['malaysian_restaurant']),
    _TypeRule(japanese, const [
      'japanese_restaurant',
      'japanese_curry_restaurant',
      'japanese_izakaya_restaurant',
      'sushi_restaurant',
      'ramen_restaurant',
      'tonkatsu_restaurant',
      'yakiniku_restaurant',
      'yakitori_restaurant',
    ]),
    _TypeRule(chinese, const [
      'chinese_restaurant',
      'chinese_noodle_restaurant',
      'cantonese_restaurant',
      'dim_sum_restaurant',
      'dumpling_restaurant',
      'taiwanese_restaurant',
    ]),
    _TypeRule(indian, const [
      'indian_restaurant',
      'north_indian_restaurant',
      'south_indian_restaurant',
      'bangladeshi_restaurant',
      'pakistani_restaurant',
      'sri_lankan_restaurant',
    ]),
    _TypeRule(korean, const [
      'korean_restaurant',
      'korean_barbecue_restaurant',
    ]),
    _TypeRule(thai, const ['thai_restaurant']),
    _TypeRule(vietnamese, const ['vietnamese_restaurant']),
    _TypeRule(indonesian, const ['indonesian_restaurant']),
    _TypeRule(italian, const ['pizza_restaurant', 'pizza_delivery']),
    _TypeRule(italian, const ['italian_restaurant']),
    _TypeRule(mexican, const [
      'mexican_restaurant',
      'taco_restaurant',
      'burrito_restaurant',
      'tex_mex_restaurant',
    ]),
    _TypeRule(middleEastern, const [
      'middle_eastern_restaurant',
      'lebanese_restaurant',
      'turkish_restaurant',
      'falafel_restaurant',
      'kebab_shop',
      'shawarma_restaurant',
      'persian_restaurant',
    ]),
    _TypeRule(cafeDessert, const [
      'dessert_restaurant',
      'dessert_shop',
      'cake_shop',
      'bakery',
      'pastry_shop',
      'donut_shop',
      'ice_cream_shop',
      'confectionery',
    ]),
    _TypeRule(cafeDessert, const [
      'cafe',
      'coffee_shop',
      'coffee_roastery',
      'coffee_stand',
      'tea_house',
    ]),
    _TypeRule(western, const [
      'western_restaurant',
      'american_restaurant',
      'hamburger_restaurant',
      'fast_food_restaurant',
      'steak_house',
      'barbecue_restaurant',
      'bar_and_grill',
    ]),
  ];

  static final _nameRules = <_NameRule>[
    _NameRule(local, const [
      'nasi lemak',
      'kopitiam',
      'warung',
      'mamak',
      'nasi kandar',
    ]),
    _NameRule(japanese, const [
      'sushi',
      'ramen',
      'izakaya',
      'yakitori',
      'yakiniku',
      'udon',
      'soba',
    ]),
    _NameRule(korean, const ['korean', 'kimchi', 'tteokbokki']),
    _NameRule(thai, const ['thai', 'tom yum']),
    _NameRule(vietnamese, const ['vietnamese', 'pho ']),
    _NameRule(indian, const ['banana leaf', 'biryani', 'briyani']),
    _NameRule(chinese, const ['dim sum', 'bak kut teh']),
    _NameRule(italian, const ['italian', 'pasta', 'pizza']),
    _NameRule(mexican, const ['taco', 'burrito']),
    _NameRule(middleEastern, const ['shawarma', 'kebab', 'falafel']),
    _NameRule(indonesian, const ['ayam penyet', 'nasi padang']),
    _NameRule(western, const ['burger', 'steak', 'grill']),
    _NameRule(cafeDessert, const [
      'cafe',
      'coffee',
      'kopi',
      'dessert',
      'cake',
      'bakery',
      'ice cream',
    ]),
  ];
}

class _TypeRule {
  const _TypeRule(this.cuisine, this.types);

  final RestaurantCuisine cuisine;
  final List<String> types;

  bool matches(String type) => types.contains(type);
}

class _NameRule {
  const _NameRule(this.cuisine, this.keywords);

  final RestaurantCuisine cuisine;
  final List<String> keywords;
}
