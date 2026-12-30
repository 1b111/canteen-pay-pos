// Uganda's regions, sub-regions and districts: the same list as the
// portal's school form (136 districts, checked against Wikipedia's
// Districts of Uganda, November 2026). Generated; edit the portal's list
// and regenerate rather than changing names here by hand.

const ugPlaces = <String, Map<String, List<String>>>{
  'Central': {
    'Kampala': ['Kampala'],
    'Buganda North': [
      'Buikwe',
      'Buvuma',
      'Kasanda',
      'Kayunga',
      'Kiboga',
      'Kyankwanzi',
      'Luweero',
      'Mityana',
      'Mubende',
      'Mukono',
      'Nakaseke',
      'Nakasongola',
    ],
    'Buganda South': [
      'Bukomansimbi',
      'Butambala',
      'Gomba',
      'Kalangala',
      'Kalungu',
      'Kyotera',
      'Lwengo',
      'Lyantonde',
      'Masaka',
      'Mpigi',
      'Rakai',
      'Sembabule',
      'Wakiso',
    ],
  },
  'Western': {
    'Bunyoro': [
      'Buliisa',
      'Hoima',
      'Kagadi',
      'Kakumiro',
      'Kibaale',
      'Kikuube',
      'Kiryandongo',
      'Masindi',
    ],
    'Tooro': [
      'Bundibugyo',
      'Bunyangabu',
      'Kabarole',
      'Kamwenge',
      'Kasese',
      'Kitagwenda',
      'Kyegegwa',
      'Kyenjojo',
      'Ntoroko',
    ],
    'Ankole': [
      'Buhweju',
      'Bushenyi',
      'Ibanda',
      'Isingiro',
      'Kazo',
      'Kiruhura',
      'Mbarara',
      'Mitooma',
      'Ntungamo',
      'Rubirizi',
      'Rwampara',
      'Sheema',
    ],
    'Kigezi': ['Kabale', 'Kanungu', 'Kisoro', 'Rubanda', 'Rukiga', 'Rukungiri'],
  },
  'Eastern': {
    'Busoga': [
      'Bugiri',
      'Bugweri',
      'Buyende',
      'Iganga',
      'Jinja',
      'Kaliro',
      'Kamuli',
      'Luuka',
      'Mayuge',
      'Namayingo',
      'Namutumba',
    ],
    'Bukedi': [
      'Budaka',
      'Busia',
      'Butaleja',
      'Butebo',
      'Kibuku',
      'Pallisa',
      'Tororo',
    ],
    'Bugisu': [
      'Bududa',
      'Bulambuli',
      'Manafwa',
      'Mbale',
      'Namisindwa',
      'Sironko',
    ],
    'Sebei': ['Bukwo', 'Kapchorwa', 'Kween'],
    'Teso': [
      'Amuria',
      'Bukedea',
      'Kaberamaido',
      'Kalaki',
      'Kapelebyong',
      'Katakwi',
      'Kumi',
      'Ngora',
      'Serere',
      'Soroti',
    ],
  },
  'West Nile': {
    'West Nile': [
      'Arua',
      'Koboko',
      'Madi-Okollo',
      'Maracha',
      'Nebbi',
      'Pakwach',
      'Terego',
      'Yumbe',
      'Zombo',
    ],
    'Madi': ['Adjumani', 'Moyo', 'Obongi'],
  },
  'Northern': {
    'Acholi': [
      'Agago',
      'Amuru',
      'Gulu',
      'Kitgum',
      'Lamwo',
      'Nwoya',
      'Omoro',
      'Pader',
    ],
    'Lango': [
      'Alebtong',
      'Amolatar',
      'Apac',
      'Dokolo',
      'Kole',
      'Kwania',
      'Lira',
      'Otuke',
      'Oyam',
    ],
    'Karamoja': [
      'Abim',
      'Amudat',
      'Kaabong',
      'Karenga',
      'Kotido',
      'Moroto',
      'Nabilatuk',
      'Nakapiripirit',
      'Napak',
    ],
  },
};

/// Where a district sits, found by name ("Wakiso", "wakiso district").
({String region, String subRegion, String district})? findDistrict(
  String name,
) {
  String norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'\b(district|city|municipality)\b'), '')
      .replaceAll(RegExp(r'[^a-z]'), '');
  final want = norm(name);
  if (want.isEmpty) return null;
  for (final r in ugPlaces.entries) {
    for (final s in r.value.entries) {
      for (final d in s.value) {
        if (norm(d) == want) {
          return (region: r.key, subRegion: s.key, district: d);
        }
      }
    }
  }
  return null;
}
