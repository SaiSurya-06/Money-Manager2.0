import 'dart:math' as math;
import 'dart:typed_data';

import 'package:sqflite_common/sqlite_api.dart' show ConflictAlgorithm, DatabaseExecutor;

import '../finance/ledger_rules.dart';

/// Finds the user's records by meaning ("eating out" finds "Swiggy order"), on this phone only.
///
/// record_vector is derived from transaction_log, in the same database: one row per distinct title and
/// category. [sync] reconciles it, so it is right whoever wrote the records, and nothing but [sync]
/// writes it: a trigger here could stop money records from saving. Records marked Private, notes and
/// tags are never in it.
///
/// shortcut: a vector is hashed words, letter groups and a short list of related words, not a neural
/// model, so a meaning outside [_concepts] is found only by its spelling. Add words there (and raise
/// [_version]), or move to an on-device model, if users report questions it misses.
class RecordIndex {
  RecordIndex._();

  /// Part of every key, so a change to [vector] or [_concepts] rebuilds the rows at the next sync.
  static const _version = 4;

  static const _size = 256;

  /// The first places hold the related-word groups, apart from the hashed words, so they never collide.
  static const _conceptSlots = 40;

  /// The least likeness that counts as a match, set on the labelled questions in record_index_test.dart.
  static const _floor = 0.3;

  /// How much of the likeness is meaning, the rest spelling.
  static const _meaningShare = 0.45;

  /// What is indexed, one row per ledger row, with its key as `text`. A split counts through its parts, each
  /// in its own category, so nothing counts twice; a part goes by its parent's title and privacy.
  static String get rows => '(SELECT * FROM $allRows WHERE is_private = 0)';

  /// [rows] with the Private ones, for the total of a whole category only: their titles are never sent or indexed.
  static String get allRows => '''(SELECT
        '$_version' || char(10) || lower(trim(COALESCE(p.title, r.title))) || char(10) || lower(COALESCE(c.name, '')) AS text,
        COALESCE(p.title, r.title) AS title, COALESCE(c.name, 'Uncategorised') AS category, r.type AS type,
        r.date AS date, r.amount_minor AS amount_minor, COALESCE(r.parent_id, r.id) AS record,
        r.parent_id IS NOT NULL AS is_part, max(r.is_private, COALESCE(p.is_private, 0)) AS is_private
      FROM ${LedgerRules.categoryRows} r
        LEFT JOIN transaction_log p ON p.id = r.parent_id
        LEFT JOIN category c ON c.id = r.category_id
      WHERE r.is_internal = 0 AND r.type IN ('expense', 'income'))''';

  /// Adds the texts the ledger gained and removes those it no longer holds.
  static Future<void> sync(DatabaseExecutor db) async {
    await db.execute('CREATE TABLE IF NOT EXISTS record_vector (text TEXT PRIMARY KEY, vector BLOB NOT NULL)');
    final missing = await db.rawQuery(
        'SELECT DISTINCT text FROM $rows WHERE text NOT IN (SELECT text FROM record_vector)');
    // In small batches, so a first run over a long history never holds up the screen or a save.
    for (var i = 0; i < missing.length; i += 200) {
      final batch = db.batch();
      for (final r in missing.skip(i).take(200)) {
        final text = r['text'] as String;
        batch.insert('record_vector', {'text': text, 'vector': vector(_words(text)).buffer.asUint8List()},
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await batch.commit(noResult: true);
    }
    // Last, so a record made Private while the vectors were worked out leaves nothing behind.
    await db.delete('record_vector', where: 'text NOT IN (SELECT text FROM $rows)');
  }

  /// The keys of [rows] that mean something like [question], with how alike they are (0 to about 1). Empty when
  /// the question names nothing to look for ("what is my net worth").
  ///
  /// [longer] gets the longer titles that hold the name asked for ("Paid Ramesh for painting" for "Ramesh"): often
  /// another shop or person, so only for when none of the others has a record in the period.
  static Future<Map<String, double>> search(DatabaseExecutor db, String question, {Map<String, double>? longer}) async {
    if (!namesSomething(question)) return const {};
    final asked = vector(question);
    await sync(db);
    // shortcut: every vector is compared, a few milliseconds for thousands; add an index beyond that.
    final terms = _terms(_wordsOf(question)).toSet();
    final groups = {for (final t in terms) ...?_wholeGroups[t]};
    final scores = <String, double>{};
    final inGroup = <String>{};
    var (closest, best) = ('', 0.0);
    for (final r in await db.query('record_vector')) {
      final text = r['text'] as String;
      // Copied: the database's bytes may not start where a list of floats can.
      final its = Float32List.view(Uint8List.fromList(r['vector'] as Uint8List).buffer);
      final score = scores[text] = _likeness(asked, its);
      if (score > best) (closest, best) = (text, score);
      if (groups.any((g) => its[g] != 0)) inGroup.add(text);
    }
    // Next to a close match, a loose one is noise: "swiggy" is not a question about every restaurant. A question
    // about a whole group is: "cabs" means Uber too, though one title says "Cab". Not when it also names the
    // shop or person of the closest title ("dinner at Rajdhani").
    final titleTerms = closest.isEmpty ? const <String>[] : _terms(_wordsOf(_words(closest).split('\n').first));
    final namesOne = terms.any((t) => !_wholeGroups.containsKey(t) && !_commonWords.contains(t) && titleTerms.contains(t));
    // Every word of the name asked for: "office lunch" is not the "Office chair".
    final name = {for (final t in terms) if (namesOne && titleTerms.contains(t)) t};
    bool holdsName(String text) {
      final words = _terms(_wordsOf(_words(text).split('\n').first));
      return name.every((t) => words.any((w) => w == t || _nearly(w, t)));
    }

    final found = <String, double>{};
    for (final MapEntry(key: text, value: score) in scores.entries) {
      if (score < _floor) continue;
      final close = score >= best * 0.65;
      if (!namesOne) {
        if (close || inGroup.contains(text)) found[text] = score;
      } else if (close ? name.length < 2 || holdsName(text) : holdsName(text)) {
        (close ? found : longer)?[text] = score;
      }
    }
    return found;
  }

  /// Whether [question] holds a word to look for, beyond the words of any question about money.
  static bool namesSomething(String question) => vector(question).any((v) => v != 0);

  static double _likeness(Float32List a, Float32List b) {
    var sum = 0.0;
    for (var i = 0; i < _size; i++) {
      sum += a[i] * b[i];
    }
    return sum;
  }

  /// A key without its version: the title, then the category on its own line.
  static String _words(String key) => key.substring(key.indexOf('\n') + 1);

  /// [text] as [_size] numbers of total length about 1, or all zero when it holds only [_stopWords]. A second
  /// line (the category) weighs less than the first.
  static Float32List vector(String text) {
    final out = Float32List(_size);
    void add(String feature, double weight) {
      final h = _hash(feature);
      out[_conceptSlots + (h >> 1) % (_size - _conceptSlots)] += h.isOdd ? weight : -weight;
    }

    final lines = [for (final line in text.split('\n')) _wordsOf(line)];
    for (final (i, words) in lines.indexed) {
      for (final w in words) {
        final weight = (i == 0 ? 1.0 : 0.6) * (_commonWords.contains(w) ? 0.3 : 1.0);
        // Letter groups carry a longer word, so a typo still finds it; a short one needs the word itself.
        add(w, weight * 0.6);
        final padded = '^$w\$';
        final groups = padded.length - 2;
        for (var j = 0; j < groups; j++) {
          add(padded.substring(j, j + 3), weight * 0.2 * w.length / math.sqrt(groups));
        }
      }
    }
    final filed = lines.length > 1 ? _conceptsOf(lines[1]) : const <int>{};
    final byRoad = {...?_conceptWords['transport'], ...?_conceptWords['travel']};
    bool otherMeaning(String w) =>
        _twoMeanings.contains(w) &&
        filed.isNotEmpty &&
        filed.intersection(_conceptWords[w]!).isEmpty &&
        !(w == 'auto' && filed.any(byRoad.contains)); // an auto under Transport is a ride
    var concepts = _conceptsOf([for (final w in lines.first) if (!otherMeaning(w)) w]);
    // The category says what a title is about only when the title does not.
    if (concepts.isEmpty) concepts = filed;
    // The meaning has a fixed share of the whole, so a long title does not dilute it.
    final spelling = math.sqrt(out.fold<double>(0, (s, v) => s + v * v));
    final share = concepts.isEmpty ? 0.0 : spelling == 0 ? 1.0 : _meaningShare;
    if (spelling > 0) {
      for (var i = 0; i < _size; i++) {
        out[i] *= math.sqrt(1 - share) / spelling;
      }
    }
    // The fourth root, not the square root: "Dinner and movie with kids" is still found as eating out.
    for (final c in concepts) {
      out[c] = math.sqrt(share / math.sqrt(concepts.length));
    }
    return out;
  }

  /// The words of [line] that say what it is about.
  static List<String> _wordsOf(String line) => [for (final m in _word.allMatches(line.toLowerCase())) _stem(m[0]!)]
    ..removeWhere((w) => w.length < 2 || _stopWords.contains(w) || _number.hasMatch(w));

  // A count, an amount or a day ("1st", "5th").
  static final _number = RegExp(r'^\d+(?:st|nd|rd|th|k)?$');

  static final _word = RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true);

  /// Plurals only: "groceries" and "grocery", "cabs" and "cab".
  static String _stem(String w) => w.length > 6 && w.endsWith('ies')
      ? '${w.substring(0, w.length - 3)}y'
      : w.length > 3 && w.endsWith('s') && !w.endsWith('ss')
          ? w.substring(0, w.length - 1)
          : w;

  /// FNV-1a: the same on every run and phone, which String.hashCode does not promise.
  static int _hash(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h;
  }

  /// [words] as [_conceptWords] has them: a pair as one ("phone bill" is not a phone), a typo as the word meant.
  static List<String> _terms(List<String> words, {bool exact = false}) {
    final terms = <String>[];
    for (var i = 0; i < words.length; i++) {
      final word = words[i];
      final pair = i + 1 < words.length ? '$word ${words[i + 1]}' : '';
      if (_conceptWords.containsKey(pair)) {
        terms.add(pair);
        i++;
      } else {
        terms.add(exact || _conceptWords.containsKey(word) || _commonWords.contains(word)
            ? word
            : _conceptWords.keys.where((k) => _nearly(word, k)).firstOrNull ?? word);
      }
    }
    return terms;
  }

  static Set<int> _conceptsOf(List<String> words, {bool exact = false}) =>
      {for (final t in _terms(words, exact: exact)) ...?_conceptWords[t]};

  /// What people choose to spend on, and can choose less of, each with a word of its group.
  static const _choices = {
    'Eating out': 'dinner', 'Coffee': 'latte', 'Tea': 'tea', 'Snacks and sweets': 'snack', 'Cabs and autos': 'cab',
    'Clothes and shoes': 'clothes', 'Shopping sites': 'flipkart', 'Subscriptions': 'netflix', 'Films and shows': 'movie',
    'Beauty and grooming': 'haircut', 'Drinks and smoking': 'beer',
  };

  /// What must be paid, or is not spending less of: one of these in a title or its category and it is no choice
  /// ("Flipkart EMI", "School auto fee", "DMart shopping" under Groceries).
  static const _needs = [
    'grocery', 'emi', 'school', 'rent', 'insurance', 'sip', 'electricity', 'water bill', 'lpg', 'medicine', 'doctor', 'maid',
  ];
  static final _needGroups = {for (final w in _needs) ...?_conceptWords[_conceptKey(w)]};
  static final _toPerson = RegExp(r'\b(?:sent|send|transfer(?:red)?|given|gave|lent|loan|paid) to\b', caseSensitive: false);

  /// The [_choices] name of what [title] under [category] was spent on; null for anything else, such as rent, a
  /// deposit or money sent to a person. Exact words only: "Sweety" is a name, not a sweet.
  static String? choice(String title, [String category = '']) {
    if (_toPerson.hasMatch(title)) return null;
    final groups = _conceptsOf(_wordsOf(title), exact: true);
    if (groups.any(_needGroups.contains) || _conceptsOf(_wordsOf(category), exact: true).any(_needGroups.contains)) return null;
    for (final MapEntry(key: name, value: word) in _choices.entries) {
      if (_conceptWords[_conceptKey(word)]!.any(groups.contains)) return name;
    }
    return null;
  }

  /// Whether [a] is [b] with one letter missed, added, changed or swapped. Short words differ by a
  /// letter without being typos ("cab", "car").
  static bool _nearly(String a, String b) {
    if (a.length < 5 || b.length < 5 || a[0] != b[0] || (a.length - b.length).abs() > 1) return false;
    var i = 0;
    while (i < a.length && i < b.length && a[i] == b[i]) {
      i++;
    }
    String rest(String s, int from) => from <= s.length ? s.substring(from) : '';
    return rest(a, i + 1) == rest(b, i + 1) ||
        rest(a, i + 1) == rest(b, i) ||
        rest(a, i) == rest(b, i + 1) ||
        (i + 1 < a.length && i + 1 < b.length && a[i] == b[i + 1] && a[i + 1] == b[i] && rest(a, i + 2) == rest(b, i + 2));
  }

  /// Words that shape a question or name a figure the facts already carry, never what was bought.
  static final _stopWords = {
    for (final w in 'a about above account actually afford after again ago all already also always am amount an and any '
            'anything are as at average avg back balance be been before below best between big biggest budget but buy bought by can '
            'cash category change compare could cost cover current cut daily date day days debt did do does doing done down due '
            'during each earn earned enough entry even ever every everything exact expense expensive explain far few financial '
            'finance find first for from fund get getting give go goal goals going good got great had half has have having '
            'health healthy hello help hey hi high highest how i if in income increase inr into is it items join just keep kept know '
            'largest last latest least left less let like list little long look lot low lower make many max me mean min mine '
            'money month months monthly more most much my name need net new next no not now of ok okay on once one only or other '
            'our out over overall own paid past pay paying per please possible previous price purchase put quick rather really '
            'reason recent record records reduce right rs rupees same save saved saving savings say score see set shall should show '
            'since so some spare spend spending spends spent still stop suggest summary sure take tell than thank thanks that '
            'the their them then there these they thing things think this those time times tip tips to today together told too '
            'total track transaction transactions trend try type under until up us use usual usually very want was way we week '
            'weekend weekly weeks well went were what when where whether which while who why will with within without work worth '
            'would wrong year yearly years yes yesterday yet you your january february march april may june july august september '
            'october november december jan feb mar apr jun jul aug sep sept oct nov dec monday tuesday wednesday thursday friday '
            'saturday sunday kitna kitne kitni kharcha kharch kahan kya hai mera mere meri ka ke ki ko mein se par ho hua '
            'vs versus compared comparing comparison overspend overspending overspent costing bit extra normal normally till '
            'onwards upto lately approx approximately roughly exactly bro sir pls plz breakdown split details detail amt '
            'totally wise monthwise increased decreased increasing rise risen gone higher control dont using quarter couple '
            'second two three four five six seven often frequently analysis analyse analyze idea kindly myself regarding '
            'related towards toward'
        .split(' '))
      _stem(w),
  };

  /// In many titles whatever they are for, so they say little.
  static const _commonWords = {
    'bill', 'card', 'charge', 'credit', 'fee', 'online', 'order', 'payment', 'recharge', 'refund', 'ride', 'shop', 'shopping',
    'store', 'ticket',
  };

  /// Words that mean nearly the same thing when money is spent in India. Narrower than the categories the
  /// planner and AiCategorizationHelper file words under, where groceries and restaurants are both Food;
  /// the user's own category name is already in the text. A capital marks a shop or one thing of its kind: a
  /// question about it ("swiggy", "biryani") is not about the whole group, as one about "dinner" is.
  static const _concepts = [
    // eating out and food delivery
    'Swiggy,Zomato,EatSure,Dominos,Pizza,KFC,McDonald,Burger,restaurant,dinner,lunch,breakfast,brunch,Biryani,Cafe,dine,dining,'
        'eating,eat,ate,meal,Tiffin,Canteen,Mess,Dhaba,takeaway,takeout,food delivery,food order,Dosa,Idli,Thali,Barbeque,Momo,'
        'Hot Dog,Zomato Gold,Noodles,Fried Rice,Shawarma,Parotta',
    // coffee
    'coffee,Latte,Starbucks,CCD,Barista,cafe',
    // tea
    'tea,chai',
    // snacks and sweets
    'snack,Juice,Bakery,Dessert,Ice Cream,Icecream,Pani Puri,Panipuri,Samosa,Chaat,Sweet,Cake,Pastry,Biscuit,Waffle,'
        'Chocolate,Chips,Puff,Laddu,Pinni,Jalebi,Cookie,Bhel,Vada,Pakoda,Pakora,Bajji,Popcorn,Donut,Namkeen,Mixture,Lassi,'
        'Milkshake,Kulfi,Cool Drink,Cooldrink,Coke,Soda,Sugarcane,Coconut Water,Maggi',
    // groceries
    'grocery,Blinkit,Zepto,BigBasket,Big Basket,Instamart,Swiggy Instamart,DMart,D Mart,JioMart,supermarket,hypermarket,kirana,'
        'Vegetable,Veggies,Sabzi,Fruit,Milk,grocery shopping,ration,provision,Egg,Atta,Big Bazaar,Reliance Fresh,Ratnadeep',
    // cabs and autos
    'Uber,Ola,Rapido,cab,taxi,auto,autorickshaw,rickshaw,share auto,Namma Yatri,BluSmart,Lyft,bike taxi',
    // fuel
    'petrol,diesel,fuel,cng,petrol pump,petrol bunk,HPCL,BPCL,IOCL,Indian Oil,Bharat Petroleum,ev charging',
    // buses, trains and other public transport
    'Bus,Metro,train,IRCTC,RedBus,railway,commute,transport,local pass,Bus Pass,Metro Card',
    // trips
    'flight,book flight,flight ticket,hotel,book hotel,Goa,IndiGo,MakeMyTrip,Goibibo,OYO,Airbnb,trip,vacation,holiday,travel,'
        'IRCTC,resort,tour,Visa,Train',
    // babies and children
    'baby,diaper,nappy,Pampers,Huggies,Cerelac,FirstCry,infant,newborn,Toy,kid,child,children,Stroller,Daycare,Creche',
    // pets
    'pet,dog,cat,puppy,kitten,vet,veterinary,Pedigree,Whiskas,Royal Canin,dog food,cat food,pet food,grooming pet',
    // medicines
    'medicine,pharmacy,PharmEasy,Apollo,MedPlus,1MG,NetMeds,chemist,medical,tablet,syrup,Vitamin,meds',
    // doctors and tests
    'doctor,dr,hospital,clinic,dentist,dental,diagnostic,checkup,check up,consultation,physiotherapy,medical,blood test,scan,surgery',
    // subscriptions and streaming
    'subscription,Netflix,Spotify,Prime,Amazon Prime,Hotstar,YouTube,YouTube Premium,Spotify Premium,Hotstar Premium,JioCinema,'
        'SonyLIV,Zee5,iCloud,ott,streaming,Audible,ChatGPT,membership,Google One',
    // films and shows
    'movie,cinema,PVR,INOX,BookMyShow,theatre,theater,film,Concert,multiplex',
    // phone and internet
    'recharge,Jio,Airtel,Vodafone,BSNL,broadband,wifi,internet,phone bill,mobile bill,phone recharge,postpaid,prepaid,telecom,'
        'fibernet,mobile recharge',
    // electricity
    'electricity,electric,power,BESCOM,TNEB,current bill,utility',
    // water
    'water bill,drinking water,water tanker,utility',
    // cooking gas
    'gas,lpg,cylinder,Indane,gas cylinder,utility',
    // home rent
    'rent,landlord,society maintenance,flat maintenance,pg,hostel,house rent,lease,room rent',
    // help at home
    'maid,Cook,househelp,house help,Driver,cleaner,Nanny,servant,domestic help,Watchman,Gardener',
    // clothes and shoes
    'clothes,clothes shopping,cloth,clothing,Dress,Shirt,Tshirt,Jeans,Shoe,Footwear,Sandal,Myntra,Ajio,Kurta,Saree,Zara,fashion,'
        'apparel,Westside,Jacket,Tailor',
    // shopping sites
    'Amazon,Flipkart,Meesho,shopping,Snapdeal,Tata Cliq',
    // devices
    'Phone,iPhone,Smartphone,Laptop,Headphone,Earbud,Earphone,Charger,Power Bank,Croma,gadget,electronic,TV,Television,'
        'Tablet PC,Samsung Tablet,Computer,Camera',
    // beauty and grooming
    'salon,haircut,hair cut,parlour,parlor,spa,Nykaa,cosmetic,makeup,barber,grooming,skincare,facial,beauty',
    // fitness and sport
    'gym,Gold Gym,Cult,CultFit,fitness,Yoga,Protein,Decathlon,sport,Swimming,Badminton,Cricket,workout,exercise',
    // education
    'school,tuition,college,course,Book,Udemy,exam,coaching,stationery,education,class,school fee,university,Kindle',
    // insurance
    'insurance,auto insurance,LIC,premium,policy,term plan',
    // loans
    'emi,loan,Home Loan,Car Loan,Personal Loan,Gold Loan,Auto Loan',
    // investments
    'sip,mutual,Groww,Zerodha,Upstox,Kuvera,stock,share,PPF,NPS,investment,invest,invested,investing,Fixed Deposit,Recurring Deposit',
    // gifts and functions
    'gift,Birthday,Wedding,Festival,Diwali,party,present,Anniversary',
    // giving
    'donation,Temple,charity,offering,zakat',
    // running a vehicle
    'mechanic,garage,Tyre,Puncture,Car Wash,car maintenance,bike maintenance,bike service,car service,servicing,Parking,toll,'
        'FASTag,vehicle repair,bike repair,car repair',
    // drinks and smoking
    'Beer,Wine,Whisky,Whiskey,alcohol,liquor,Bar,Pub,Cigarette,smoking,drink,Rum,Vodka',
    // pay from work
    'salary,payroll,stipend,wage,paycheck,bonus,payslip',
    // gold and jewellery
    'gold,Silver,jewellery,jewelry,jeweller,Tanishq,ornament',
    // home repairs and furniture
    'furniture,IKEA,Pepperfry,Curtain,Plumber,plumbing,Electrician,Carpenter,Paint,Painting,appliance,Fridge,Sofa,Mattress,home repair',
  ];

  /// Pairs in which a word above means something else, or nothing that is bought.
  static const _noConcept = 'auto debit,auto renewal,prime minister,share market,stock market,bar soap,paint ball';

  /// Words with a second common meaning, which the user's own category settles: "Tablet" under Electronics.
  static const _twoMeanings = {'auto', 'tablet', 'share', 'power'};

  /// The groups each word belongs to.
  static final _conceptWords = _groupsBy((w) => true)
    ..addAll({for (final w in _noConcept.split(',')) _conceptKey(w): const {}});

  /// The groups a question with the word is about as a whole.
  static final _wholeGroups = _groupsBy((w) => w == w.toLowerCase());

  static String _conceptKey(String w) => w.toLowerCase().split(' ').map(_stem).join(' ');

  static Map<String, Set<int>> _groupsBy(bool Function(String word) wanted) {
    assert(_concepts.length <= _conceptSlots);
    final words = <String, Set<int>>{};
    for (final (i, list) in _concepts.indexed) {
      for (final w in list.split(',').where(wanted)) {
        words.putIfAbsent(_conceptKey(w), () => {}).add(i);
      }
    }
    return words;
  }
}
