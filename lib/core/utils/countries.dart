import 'dart:ui' show Locale, PlatformDispatcher;

/// Country metadata used for Telegram phone number country selection.
class CountryDialCode {
  const CountryDialCode({
    required this.name,
    required this.isoCode,
    required this.dialCode,
  });

  final String name;
  final String isoCode;
  final String dialCode;

  /// Dial code stripped of formatting hyphens (e.g. `+1-684` -> `+1684`) for
  /// E.164 phone number submission.
  String get cleanDialCode => dialCode.replaceAll('-', '');

  /// Regional indicator flag emoji derived from the 2-letter ISO 3166-1 code.
  String get flagEmoji {
    final upper = isoCode.toUpperCase();
    if (upper.length != 2) return '';
    final first = upper.codeUnitAt(0);
    final second = upper.codeUnitAt(1);
    if (first < 0x41 || first > 0x5A || second < 0x41 || second > 0x5A) {
      return '';
    }
    return String.fromCharCode(0x1F1E6 + (first - 0x41)) +
        String.fromCharCode(0x1F1E6 + (second - 0x41));
  }
}

/// Finds a country by 2-letter ISO code (case-insensitive), or `null`.
CountryDialCode? findCountryByIso(String? isoCode) {
  if (isoCode == null || isoCode.trim().isEmpty) return null;
  final target = isoCode.trim().toUpperCase();
  for (final c in kCountries) {
    if (c.isoCode == target) return c;
  }
  return null;
}

/// Auto-detects the user's country using device locale first, then timezone
/// name / UTC offset as a fallback, defaulting to United States (`+1`).
CountryDialCode detectDefaultCountry({
  Locale? locale,
  String? timeZoneName,
  int? timeZoneOffsetMinutes,
}) {
  final effectiveLocale = locale ?? PlatformDispatcher.instance.locale;
  final byLocale = findCountryByIso(effectiveLocale.countryCode);
  if (byLocale != null) return byLocale;

  final now = DateTime.now();
  final tz = (timeZoneName ?? now.timeZoneName).trim();
  final tzLower = tz.toLowerCase();
  final offsetMinutes = timeZoneOffsetMinutes ?? now.timeZoneOffset.inMinutes;

  String? inferredIso;
  if (tzLower.contains('india') ||
      tzLower.contains('kolkata') ||
      tzLower.contains('calcutta') ||
      (tz == 'IST' && offsetMinutes == 330) ||
      offsetMinutes == 330) {
    inferredIso = 'IN';
  } else if (tzLower.contains('london') || tz == 'BST' || tz == 'GMT') {
    inferredIso = 'GB';
  } else if (tzLower.contains('tokyo') || tz == 'JST' || offsetMinutes == 540) {
    inferredIso = 'JP';
  } else if (tzLower.contains('singapore') || tz == 'SGT') {
    inferredIso = 'SG';
  } else if (tzLower.contains('dubai') || tz == 'GST') {
    inferredIso = 'AE';
  } else if (tzLower.contains('sydney') ||
      tzLower.contains('melbourne') ||
      tz == 'AEST' ||
      tz == 'AEDT') {
    inferredIso = 'AU';
  } else if (tzLower.contains('berlin') ||
      tzLower.contains('cet') ||
      tz == 'CET' ||
      tz == 'CEST') {
    inferredIso = 'DE';
  } else if (tzLower.contains('paris')) {
    inferredIso = 'FR';
  } else if (tzLower.contains('toronto') || tzLower.contains('vancouver')) {
    inferredIso = 'CA';
  } else if (tz == 'EST' ||
      tz == 'EDT' ||
      tz == 'CST' ||
      tz == 'CDT' ||
      tz == 'MST' ||
      tz == 'MDT' ||
      tz == 'PST' ||
      tz == 'PDT') {
    inferredIso = 'US';
  }

  return findCountryByIso(inferredIso) ??
      findCountryByIso('US') ??
      kCountries.first;
}

const List<CountryDialCode> kCountries = [
  CountryDialCode(name: 'Afghanistan', isoCode: 'AF', dialCode: '+93'),
  CountryDialCode(name: 'Albania', isoCode: 'AL', dialCode: '+355'),
  CountryDialCode(name: 'Algeria', isoCode: 'DZ', dialCode: '+213'),
  CountryDialCode(name: 'American Samoa', isoCode: 'AS', dialCode: '+1-684'),
  CountryDialCode(name: 'Andorra', isoCode: 'AD', dialCode: '+376'),
  CountryDialCode(name: 'Angola', isoCode: 'AO', dialCode: '+244'),
  CountryDialCode(name: 'Anguilla', isoCode: 'AI', dialCode: '+1-264'),
  CountryDialCode(name: 'Antarctica', isoCode: 'AQ', dialCode: '+672'),
  CountryDialCode(name: 'Antigua and Barbuda', isoCode: 'AG', dialCode: '+1-268'),
  CountryDialCode(name: 'Argentina', isoCode: 'AR', dialCode: '+54'),
  CountryDialCode(name: 'Armenia', isoCode: 'AM', dialCode: '+374'),
  CountryDialCode(name: 'Aruba', isoCode: 'AW', dialCode: '+297'),
  CountryDialCode(name: 'Australia', isoCode: 'AU', dialCode: '+61'),
  CountryDialCode(name: 'Austria', isoCode: 'AT', dialCode: '+43'),
  CountryDialCode(name: 'Azerbaijan', isoCode: 'AZ', dialCode: '+994'),
  CountryDialCode(name: 'Bahamas', isoCode: 'BS', dialCode: '+1-242'),
  CountryDialCode(name: 'Bahrain', isoCode: 'BH', dialCode: '+973'),
  CountryDialCode(name: 'Bangladesh', isoCode: 'BD', dialCode: '+880'),
  CountryDialCode(name: 'Barbados', isoCode: 'BB', dialCode: '+1-246'),
  CountryDialCode(name: 'Belarus', isoCode: 'BY', dialCode: '+375'),
  CountryDialCode(name: 'Belgium', isoCode: 'BE', dialCode: '+32'),
  CountryDialCode(name: 'Belize', isoCode: 'BZ', dialCode: '+501'),
  CountryDialCode(name: 'Benin', isoCode: 'BJ', dialCode: '+229'),
  CountryDialCode(name: 'Bermuda', isoCode: 'BM', dialCode: '+1-441'),
  CountryDialCode(name: 'Bhutan', isoCode: 'BT', dialCode: '+975'),
  CountryDialCode(name: 'Bolivia', isoCode: 'BO', dialCode: '+591'),
  CountryDialCode(name: 'Bosnia and Herzegovina', isoCode: 'BA', dialCode: '+387'),
  CountryDialCode(name: 'Botswana', isoCode: 'BW', dialCode: '+267'),
  CountryDialCode(name: 'Brazil', isoCode: 'BR', dialCode: '+55'),
  CountryDialCode(name: 'British Indian Ocean Territory', isoCode: 'IO', dialCode: '+246'),
  CountryDialCode(name: 'British Virgin Islands', isoCode: 'VG', dialCode: '+1-284'),
  CountryDialCode(name: 'Brunei', isoCode: 'BN', dialCode: '+673'),
  CountryDialCode(name: 'Bulgaria', isoCode: 'BG', dialCode: '+359'),
  CountryDialCode(name: 'Burkina Faso', isoCode: 'BF', dialCode: '+226'),
  CountryDialCode(name: 'Burundi', isoCode: 'BI', dialCode: '+257'),
  CountryDialCode(name: 'Cambodia', isoCode: 'KH', dialCode: '+855'),
  CountryDialCode(name: 'Cameroon', isoCode: 'CM', dialCode: '+237'),
  CountryDialCode(name: 'Canada', isoCode: 'CA', dialCode: '+1'),
  CountryDialCode(name: 'Cape Verde', isoCode: 'CV', dialCode: '+238'),
  CountryDialCode(name: 'Cayman Islands', isoCode: 'KY', dialCode: '+1-345'),
  CountryDialCode(name: 'Central African Republic', isoCode: 'CF', dialCode: '+236'),
  CountryDialCode(name: 'Chad', isoCode: 'TD', dialCode: '+235'),
  CountryDialCode(name: 'Chile', isoCode: 'CL', dialCode: '+56'),
  CountryDialCode(name: 'China', isoCode: 'CN', dialCode: '+86'),
  CountryDialCode(name: 'Christmas Island', isoCode: 'CX', dialCode: '+61'),
  CountryDialCode(name: 'Cocos Islands', isoCode: 'CC', dialCode: '+61'),
  CountryDialCode(name: 'Colombia', isoCode: 'CO', dialCode: '+57'),
  CountryDialCode(name: 'Comoros', isoCode: 'KM', dialCode: '+269'),
  CountryDialCode(name: 'Cook Islands', isoCode: 'CK', dialCode: '+682'),
  CountryDialCode(name: 'Costa Rica', isoCode: 'CR', dialCode: '+506'),
  CountryDialCode(name: 'Croatia', isoCode: 'HR', dialCode: '+385'),
  CountryDialCode(name: 'Cuba', isoCode: 'CU', dialCode: '+53'),
  CountryDialCode(name: 'Curacao', isoCode: 'CW', dialCode: '+599'),
  CountryDialCode(name: 'Cyprus', isoCode: 'CY', dialCode: '+357'),
  CountryDialCode(name: 'Czech Republic', isoCode: 'CZ', dialCode: '+420'),
  CountryDialCode(name: 'Democratic Republic of the Congo', isoCode: 'CD', dialCode: '+243'),
  CountryDialCode(name: 'Denmark', isoCode: 'DK', dialCode: '+45'),
  CountryDialCode(name: 'Djibouti', isoCode: 'DJ', dialCode: '+253'),
  CountryDialCode(name: 'Dominica', isoCode: 'DM', dialCode: '+1-767'),
  CountryDialCode(name: 'Dominican Republic', isoCode: 'DO', dialCode: '+1-809'),
  CountryDialCode(name: 'East Timor', isoCode: 'TL', dialCode: '+670'),
  CountryDialCode(name: 'Ecuador', isoCode: 'EC', dialCode: '+593'),
  CountryDialCode(name: 'Egypt', isoCode: 'EG', dialCode: '+20'),
  CountryDialCode(name: 'El Salvador', isoCode: 'SV', dialCode: '+503'),
  CountryDialCode(name: 'Equatorial Guinea', isoCode: 'GQ', dialCode: '+240'),
  CountryDialCode(name: 'Eritrea', isoCode: 'ER', dialCode: '+291'),
  CountryDialCode(name: 'Estonia', isoCode: 'EE', dialCode: '+372'),
  CountryDialCode(name: 'Ethiopia', isoCode: 'ET', dialCode: '+251'),
  CountryDialCode(name: 'Falkland Islands', isoCode: 'FK', dialCode: '+500'),
  CountryDialCode(name: 'Faroe Islands', isoCode: 'FO', dialCode: '+298'),
  CountryDialCode(name: 'Fiji', isoCode: 'FJ', dialCode: '+679'),
  CountryDialCode(name: 'Finland', isoCode: 'FI', dialCode: '+358'),
  CountryDialCode(name: 'France', isoCode: 'FR', dialCode: '+33'),
  CountryDialCode(name: 'French Polynesia', isoCode: 'PF', dialCode: '+689'),
  CountryDialCode(name: 'Gabon', isoCode: 'GA', dialCode: '+241'),
  CountryDialCode(name: 'Gambia', isoCode: 'GM', dialCode: '+220'),
  CountryDialCode(name: 'Georgia', isoCode: 'GE', dialCode: '+995'),
  CountryDialCode(name: 'Germany', isoCode: 'DE', dialCode: '+49'),
  CountryDialCode(name: 'Ghana', isoCode: 'GH', dialCode: '+233'),
  CountryDialCode(name: 'Gibraltar', isoCode: 'GI', dialCode: '+350'),
  CountryDialCode(name: 'Greece', isoCode: 'GR', dialCode: '+30'),
  CountryDialCode(name: 'Greenland', isoCode: 'GL', dialCode: '+299'),
  CountryDialCode(name: 'Grenada', isoCode: 'GD', dialCode: '+1-473'),
  CountryDialCode(name: 'Guam', isoCode: 'GU', dialCode: '+1-671'),
  CountryDialCode(name: 'Guatemala', isoCode: 'GT', dialCode: '+502'),
  CountryDialCode(name: 'Guernsey', isoCode: 'GG', dialCode: '+44-1481'),
  CountryDialCode(name: 'Guinea', isoCode: 'GN', dialCode: '+224'),
  CountryDialCode(name: 'Guinea-Bissau', isoCode: 'GW', dialCode: '+245'),
  CountryDialCode(name: 'Guyana', isoCode: 'GY', dialCode: '+592'),
  CountryDialCode(name: 'Haiti', isoCode: 'HT', dialCode: '+509'),
  CountryDialCode(name: 'Honduras', isoCode: 'HN', dialCode: '+504'),
  CountryDialCode(name: 'Hong Kong', isoCode: 'HK', dialCode: '+852'),
  CountryDialCode(name: 'Hungary', isoCode: 'HU', dialCode: '+36'),
  CountryDialCode(name: 'Iceland', isoCode: 'IS', dialCode: '+354'),
  CountryDialCode(name: 'India', isoCode: 'IN', dialCode: '+91'),
  CountryDialCode(name: 'Indonesia', isoCode: 'ID', dialCode: '+62'),
  CountryDialCode(name: 'Iran', isoCode: 'IR', dialCode: '+98'),
  CountryDialCode(name: 'Iraq', isoCode: 'IQ', dialCode: '+964'),
  CountryDialCode(name: 'Ireland', isoCode: 'IE', dialCode: '+353'),
  CountryDialCode(name: 'Isle of Man', isoCode: 'IM', dialCode: '+44-1624'),
  CountryDialCode(name: 'Israel', isoCode: 'IL', dialCode: '+972'),
  CountryDialCode(name: 'Italy', isoCode: 'IT', dialCode: '+39'),
  CountryDialCode(name: 'Ivory Coast', isoCode: 'CI', dialCode: '+225'),
  CountryDialCode(name: 'Jamaica', isoCode: 'JM', dialCode: '+1-876'),
  CountryDialCode(name: 'Japan', isoCode: 'JP', dialCode: '+81'),
  CountryDialCode(name: 'Jersey', isoCode: 'JE', dialCode: '+44-1534'),
  CountryDialCode(name: 'Jordan', isoCode: 'JO', dialCode: '+962'),
  CountryDialCode(name: 'Kazakhstan', isoCode: 'KZ', dialCode: '+7'),
  CountryDialCode(name: 'Kenya', isoCode: 'KE', dialCode: '+254'),
  CountryDialCode(name: 'Kiribati', isoCode: 'KI', dialCode: '+686'),
  CountryDialCode(name: 'Kosovo', isoCode: 'XK', dialCode: '+383'),
  CountryDialCode(name: 'Kuwait', isoCode: 'KW', dialCode: '+965'),
  CountryDialCode(name: 'Kyrgyzstan', isoCode: 'KG', dialCode: '+996'),
  CountryDialCode(name: 'Laos', isoCode: 'LA', dialCode: '+856'),
  CountryDialCode(name: 'Latvia', isoCode: 'LV', dialCode: '+371'),
  CountryDialCode(name: 'Lebanon', isoCode: 'LB', dialCode: '+961'),
  CountryDialCode(name: 'Lesotho', isoCode: 'LS', dialCode: '+266'),
  CountryDialCode(name: 'Liberia', isoCode: 'LR', dialCode: '+231'),
  CountryDialCode(name: 'Libya', isoCode: 'LY', dialCode: '+218'),
  CountryDialCode(name: 'Liechtenstein', isoCode: 'LI', dialCode: '+423'),
  CountryDialCode(name: 'Lithuania', isoCode: 'LT', dialCode: '+370'),
  CountryDialCode(name: 'Luxembourg', isoCode: 'LU', dialCode: '+352'),
  CountryDialCode(name: 'Macau', isoCode: 'MO', dialCode: '+853'),
  CountryDialCode(name: 'North Macedonia', isoCode: 'MK', dialCode: '+389'),
  CountryDialCode(name: 'Madagascar', isoCode: 'MG', dialCode: '+261'),
  CountryDialCode(name: 'Malawi', isoCode: 'MW', dialCode: '+265'),
  CountryDialCode(name: 'Malaysia', isoCode: 'MY', dialCode: '+60'),
  CountryDialCode(name: 'Maldives', isoCode: 'MV', dialCode: '+960'),
  CountryDialCode(name: 'Mali', isoCode: 'ML', dialCode: '+223'),
  CountryDialCode(name: 'Malta', isoCode: 'MT', dialCode: '+356'),
  CountryDialCode(name: 'Marshall Islands', isoCode: 'MH', dialCode: '+692'),
  CountryDialCode(name: 'Mauritania', isoCode: 'MR', dialCode: '+222'),
  CountryDialCode(name: 'Mauritius', isoCode: 'MU', dialCode: '+230'),
  CountryDialCode(name: 'Mayotte', isoCode: 'YT', dialCode: '+262'),
  CountryDialCode(name: 'Mexico', isoCode: 'MX', dialCode: '+52'),
  CountryDialCode(name: 'Micronesia', isoCode: 'FM', dialCode: '+691'),
  CountryDialCode(name: 'Moldova', isoCode: 'MD', dialCode: '+373'),
  CountryDialCode(name: 'Monaco', isoCode: 'MC', dialCode: '+377'),
  CountryDialCode(name: 'Mongolia', isoCode: 'MN', dialCode: '+976'),
  CountryDialCode(name: 'Montenegro', isoCode: 'ME', dialCode: '+382'),
  CountryDialCode(name: 'Montserrat', isoCode: 'MS', dialCode: '+1-664'),
  CountryDialCode(name: 'Morocco', isoCode: 'MA', dialCode: '+212'),
  CountryDialCode(name: 'Mozambique', isoCode: 'MZ', dialCode: '+258'),
  CountryDialCode(name: 'Myanmar', isoCode: 'MM', dialCode: '+95'),
  CountryDialCode(name: 'Namibia', isoCode: 'NA', dialCode: '+264'),
  CountryDialCode(name: 'Nauru', isoCode: 'NR', dialCode: '+674'),
  CountryDialCode(name: 'Nepal', isoCode: 'NP', dialCode: '+977'),
  CountryDialCode(name: 'Netherlands', isoCode: 'NL', dialCode: '+31'),
  CountryDialCode(name: 'Netherlands Antilles', isoCode: 'AN', dialCode: '+599'),
  CountryDialCode(name: 'New Caledonia', isoCode: 'NC', dialCode: '+687'),
  CountryDialCode(name: 'New Zealand', isoCode: 'NZ', dialCode: '+64'),
  CountryDialCode(name: 'Nicaragua', isoCode: 'NI', dialCode: '+505'),
  CountryDialCode(name: 'Niger', isoCode: 'NE', dialCode: '+227'),
  CountryDialCode(name: 'Nigeria', isoCode: 'NG', dialCode: '+234'),
  CountryDialCode(name: 'Niue', isoCode: 'NU', dialCode: '+683'),
  CountryDialCode(name: 'North Korea', isoCode: 'KP', dialCode: '+850'),
  CountryDialCode(name: 'Northern Mariana Islands', isoCode: 'MP', dialCode: '+1-670'),
  CountryDialCode(name: 'Norway', isoCode: 'NO', dialCode: '+47'),
  CountryDialCode(name: 'Oman', isoCode: 'OM', dialCode: '+968'),
  CountryDialCode(name: 'Pakistan', isoCode: 'PK', dialCode: '+92'),
  CountryDialCode(name: 'Palau', isoCode: 'PW', dialCode: '+680'),
  CountryDialCode(name: 'Palestine', isoCode: 'PS', dialCode: '+970'),
  CountryDialCode(name: 'Panama', isoCode: 'PA', dialCode: '+507'),
  CountryDialCode(name: 'Papua New Guinea', isoCode: 'PG', dialCode: '+675'),
  CountryDialCode(name: 'Paraguay', isoCode: 'PY', dialCode: '+595'),
  CountryDialCode(name: 'Peru', isoCode: 'PE', dialCode: '+51'),
  CountryDialCode(name: 'Philippines', isoCode: 'PH', dialCode: '+63'),
  CountryDialCode(name: 'Pitcairn', isoCode: 'PN', dialCode: '+64'),
  CountryDialCode(name: 'Poland', isoCode: 'PL', dialCode: '+48'),
  CountryDialCode(name: 'Portugal', isoCode: 'PT', dialCode: '+351'),
  CountryDialCode(name: 'Puerto Rico', isoCode: 'PR', dialCode: '+1-787'),
  CountryDialCode(name: 'Qatar', isoCode: 'QA', dialCode: '+974'),
  CountryDialCode(name: 'Republic of the Congo', isoCode: 'CG', dialCode: '+242'),
  CountryDialCode(name: 'Reunion', isoCode: 'RE', dialCode: '+262'),
  CountryDialCode(name: 'Romania', isoCode: 'RO', dialCode: '+40'),
  CountryDialCode(name: 'Russia', isoCode: 'RU', dialCode: '+7'),
  CountryDialCode(name: 'Rwanda', isoCode: 'RW', dialCode: '+250'),
  CountryDialCode(name: 'Saint Barthelemy', isoCode: 'BL', dialCode: '+590'),
  CountryDialCode(name: 'Saint Helena', isoCode: 'SH', dialCode: '+290'),
  CountryDialCode(name: 'Saint Kitts and Nevis', isoCode: 'KN', dialCode: '+1-869'),
  CountryDialCode(name: 'Saint Lucia', isoCode: 'LC', dialCode: '+1-758'),
  CountryDialCode(name: 'Saint Martin', isoCode: 'MF', dialCode: '+590'),
  CountryDialCode(name: 'Saint Pierre and Miquelon', isoCode: 'PM', dialCode: '+508'),
  CountryDialCode(name: 'Saint Vincent and the Grenadines', isoCode: 'VC', dialCode: '+1-784'),
  CountryDialCode(name: 'Samoa', isoCode: 'WS', dialCode: '+685'),
  CountryDialCode(name: 'San Marino', isoCode: 'SM', dialCode: '+378'),
  CountryDialCode(name: 'Sao Tome and Principe', isoCode: 'ST', dialCode: '+239'),
  CountryDialCode(name: 'Saudi Arabia', isoCode: 'SA', dialCode: '+966'),
  CountryDialCode(name: 'Senegal', isoCode: 'SN', dialCode: '+221'),
  CountryDialCode(name: 'Serbia', isoCode: 'RS', dialCode: '+381'),
  CountryDialCode(name: 'Seychelles', isoCode: 'SC', dialCode: '+248'),
  CountryDialCode(name: 'Sierra Leone', isoCode: 'SL', dialCode: '+232'),
  CountryDialCode(name: 'Singapore', isoCode: 'SG', dialCode: '+65'),
  CountryDialCode(name: 'Sint Maarten', isoCode: 'SX', dialCode: '+1-721'),
  CountryDialCode(name: 'Slovakia', isoCode: 'SK', dialCode: '+421'),
  CountryDialCode(name: 'Slovenia', isoCode: 'SI', dialCode: '+386'),
  CountryDialCode(name: 'Solomon Islands', isoCode: 'SB', dialCode: '+677'),
  CountryDialCode(name: 'Somalia', isoCode: 'SO', dialCode: '+252'),
  CountryDialCode(name: 'South Africa', isoCode: 'ZA', dialCode: '+27'),
  CountryDialCode(name: 'South Korea', isoCode: 'KR', dialCode: '+82'),
  CountryDialCode(name: 'South Sudan', isoCode: 'SS', dialCode: '+211'),
  CountryDialCode(name: 'Spain', isoCode: 'ES', dialCode: '+34'),
  CountryDialCode(name: 'Sri Lanka', isoCode: 'LK', dialCode: '+94'),
  CountryDialCode(name: 'Sudan', isoCode: 'SD', dialCode: '+249'),
  CountryDialCode(name: 'Suriname', isoCode: 'SR', dialCode: '+597'),
  CountryDialCode(name: 'Svalbard and Jan Mayen', isoCode: 'SJ', dialCode: '+47'),
  CountryDialCode(name: 'Eswatini', isoCode: 'SZ', dialCode: '+268'),
  CountryDialCode(name: 'Sweden', isoCode: 'SE', dialCode: '+46'),
  CountryDialCode(name: 'Switzerland', isoCode: 'CH', dialCode: '+41'),
  CountryDialCode(name: 'Syria', isoCode: 'SY', dialCode: '+963'),
  CountryDialCode(name: 'Taiwan', isoCode: 'TW', dialCode: '+886'),
  CountryDialCode(name: 'Tajikistan', isoCode: 'TJ', dialCode: '+992'),
  CountryDialCode(name: 'Tanzania', isoCode: 'TZ', dialCode: '+255'),
  CountryDialCode(name: 'Thailand', isoCode: 'TH', dialCode: '+66'),
  CountryDialCode(name: 'Togo', isoCode: 'TG', dialCode: '+228'),
  CountryDialCode(name: 'Tokelau', isoCode: 'TK', dialCode: '+690'),
  CountryDialCode(name: 'Tonga', isoCode: 'TO', dialCode: '+676'),
  CountryDialCode(name: 'Trinidad and Tobago', isoCode: 'TT', dialCode: '+1-868'),
  CountryDialCode(name: 'Tunisia', isoCode: 'TN', dialCode: '+216'),
  CountryDialCode(name: 'Turkey', isoCode: 'TR', dialCode: '+90'),
  CountryDialCode(name: 'Turkmenistan', isoCode: 'TM', dialCode: '+993'),
  CountryDialCode(name: 'Turks and Caicos Islands', isoCode: 'TC', dialCode: '+1-649'),
  CountryDialCode(name: 'Tuvalu', isoCode: 'TV', dialCode: '+688'),
  CountryDialCode(name: 'U.S. Virgin Islands', isoCode: 'VI', dialCode: '+1-340'),
  CountryDialCode(name: 'Uganda', isoCode: 'UG', dialCode: '+256'),
  CountryDialCode(name: 'Ukraine', isoCode: 'UA', dialCode: '+380'),
  CountryDialCode(name: 'United Arab Emirates', isoCode: 'AE', dialCode: '+971'),
  CountryDialCode(name: 'United Kingdom', isoCode: 'GB', dialCode: '+44'),
  CountryDialCode(name: 'United States', isoCode: 'US', dialCode: '+1'),
  CountryDialCode(name: 'Uruguay', isoCode: 'UY', dialCode: '+598'),
  CountryDialCode(name: 'Uzbekistan', isoCode: 'UZ', dialCode: '+998'),
  CountryDialCode(name: 'Vanuatu', isoCode: 'VU', dialCode: '+678'),
  CountryDialCode(name: 'Vatican', isoCode: 'VA', dialCode: '+379'),
  CountryDialCode(name: 'Venezuela', isoCode: 'VE', dialCode: '+58'),
  CountryDialCode(name: 'Vietnam', isoCode: 'VN', dialCode: '+84'),
  CountryDialCode(name: 'Wallis and Futuna', isoCode: 'WF', dialCode: '+681'),
  CountryDialCode(name: 'Western Sahara', isoCode: 'EH', dialCode: '+212'),
  CountryDialCode(name: 'Yemen', isoCode: 'YE', dialCode: '+967'),
  CountryDialCode(name: 'Zambia', isoCode: 'ZM', dialCode: '+260'),
  CountryDialCode(name: 'Zimbabwe', isoCode: 'ZW', dialCode: '+263'),
];
