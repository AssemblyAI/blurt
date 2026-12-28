import Foundation

/// Curated unambiguous proper nouns, brands, accented loanwords, and two-word
/// proper-noun phrases whose standard English spelling adds capitalization,
/// apostrophes, or diacritics beyond what the lowercase ASCII model stores.
///
/// Ambiguous words with common lowercase English senses (e.g. "apple", "may",
/// "march", "will", "mark", "bill", "grace", "china", "turkey", "polish",
/// "slack", "twitter", "windows", "chrome", "excel", "zoom") are intentionally
/// omitted so ordinary lowercase words are never falsely capitalized.
nonisolated enum KeyboardProperNouns {
  private static let titleCasedWords = """
    Monday Tuesday Wednesday Thursday Friday Saturday Sunday
    January February April June July August September October November December
    Christmas Easter Halloween Thanksgiving Hanukkah Diwali Ramadan Passover Kwanzaa
    Africa America Antarctica Asia Australia Europe
    Afghanistan Albania Algeria Andorra Angola Argentina Armenia Austria Azerbaijan
    Bahamas Bahrain Bangladesh Barbados Belarus Belgium Belize Benin Bhutan Bolivia Bosnia Botswana Brazil Brunei Bulgaria Burundi
    Cambodia Cameroon Canada Colombia Congo Croatia Cuba Cyprus Czechia
    Denmark Djibouti Dominica Ecuador Egypt England Eritrea Estonia Eswatini Ethiopia
    Fiji Finland France Gabon Gambia Germany Ghana Greece Grenada Guatemala Guyana
    Haiti Honduras Hungary Iceland India Indonesia Iran Iraq Ireland Israel Italy
    Jamaica Japan Kazakhstan Kenya Kiribati Korea Kosovo Kuwait Kyrgyzstan
    Laos Latvia Lebanon Lesotho Liberia Libya Liechtenstein Lithuania Luxembourg
    Madagascar Malawi Malaysia Maldives Mali Malta Mauritania Mauritius Mexico Micronesia Moldova Monaco Mongolia Montenegro Morocco Mozambique Myanmar
    Namibia Nauru Nepal Netherlands Nicaragua Nigeria Norway Oman
    Pakistan Palau Palestine Panama Paraguay Peru Philippines Poland Portugal
    Qatar Romania Russia Rwanda Samoa Scotland Senegal Serbia Seychelles Singapore Slovakia Slovenia Somalia Spain Sudan Suriname Sweden Switzerland Syria
    Taiwan Tajikistan Tanzania Thailand Togo Tonga Tunisia Turkmenistan Tuvalu
    Uganda Ukraine Uruguay Uzbekistan Vanuatu Venezuela Vietnam Wales Yemen Zambia Zimbabwe
    Alabama Alaska Arizona Arkansas California Colorado Connecticut Delaware Florida Georgia Hawaii Idaho Illinois Indiana Iowa
    Kansas Kentucky Louisiana Maine Maryland Massachusetts Michigan Minnesota Mississippi Missouri Montana Nebraska Nevada
    Ohio Oklahoma Oregon Pennsylvania Tennessee Texas Utah Vermont Virginia Washington Wisconsin Wyoming
    Alberta Manitoba Ontario Quebec Saskatchewan
    Amsterdam Athens Atlanta Auckland Austin Baltimore Bangkok Barcelona Beijing Belfast Berkeley Berlin Birmingham Boston Brisbane Bronx Brooklyn Brussels Bucharest Budapest
    Cairo Calgary Cambridge Canberra Charlotte Chicago Cincinnati Cleveland Cologne Columbus Copenhagen Dallas Delhi Denver Detroit Dubai Dublin
    Edinburgh Florence Frankfurt Geneva Glasgow Guangzhou Guadalajara Hamburg Hanoi Harvard Havana Helsinki Hollywood Honolulu Houston
    Indianapolis Istanbul Jakarta Jerusalem Johannesburg Karachi Kolkata Kyoto Lagos Lahore Lisbon Liverpool London Lyon
    Madrid Manchester Manhattan Manila Marseille Melbourne Memphis Miami Milan Milwaukee Minneapolis Minsk Montreal Moscow Mumbai Munich
    Nairobi Naples Nashville Oakland Omaha Orlando Osaka Oslo Ottawa Oxford Paris Perth Philadelphia Pittsburgh Portland Prague Princeton
    Raleigh Reykjavik Riyadh Rome Rotterdam Sacramento Salzburg Santiago Sapporo Seattle Seoul Seville Shanghai Shenzhen
    Sofia Stanford Stockholm Stuttgart Sydney Taipei Tampa Tehran Tokyo Toronto Toulouse Tucson Tulsa Valencia Vancouver Venice Vienna Warsaw Yale Zurich
    African Albanian Algerian American Arab Arabic Argentine Armenian Asian Australian Austrian
    Bangladeshi Belgian Bengali Bosnian Brazilian British Buddhist Bulgarian Burmese Cambodian Canadian Cantonese Catholic Celtic
    Chinese Christian Colombian Croatian Cuban Czech Danish Dutch Egyptian English Estonian Ethiopian European
    Filipino Finnish French German Ghanaian Greek Gujarati Hawaiian Hebrew Hindi Hindu Hispanic Hungarian
    Icelandic Indian Indonesian Iranian Iraqi Irish Islam Islamic Israeli Italian Jamaican Japanese Javanese Jewish Judaism
    Kazakh Kenyan Korean Kurdish Latin Latina Latino Latvian Lebanese Lithuanian Macedonian Malay Malayalam Maori
    Mexican Mongolian Moroccan Muslim Nepali Nigerian Norwegian Pakistani Palestinian Persian Peruvian Portuguese
    Protestant Punjabi Romanian Russian Scandinavian Scottish Serbian Sikh Sinhalese Slavic Slovak Slovenian Somali Spanish
    Swahili Swedish Swiss Syrian Taiwanese Tamil Telugu Thai Tibetan Turkish Ukrainian Urdu Uzbek Vietnamese Welsh Yiddish Zulu
    Aaron Abigail Adam Adrian Ahmed Aiden Alan Albert Alex Alexander Alexis Alice Alicia Allison Amanda Amelia Amy Andrea Andrew Angela Anna Anne Anthony Antonio Arthur Ashley Audrey
    Barbara Benjamin Bernard Beth Beverly Bradley Brandon Brenda Brian Brittany Bruce Bryan
    Caleb Cameron Carl Carlos Carmen Caroline Catherine Charles Chloe Chris Christina Christopher Claire Colin Connor Craig Curtis Cynthia
    Daniel Danielle Danny Dave David Deborah Debra Dennis Derek Diana Diane Diego Donald Donna Dorothy Doug Douglas Dylan
    Eddie Edward Elaine Eleanor Elena Eli Elijah Elizabeth Ella Ellen Emily Emma Eric Erica Erin Ethan Eugene Eva Evelyn Ezra
    Fiona Frances Francis Francisco Frederick Gabriel Gabriella Gary Gavin George Gerald Gloria Gordon Gregory
    Hannah Harold Harriet Harvey Helen Henry Hillary Howard Hudson Hugh
    Ian Isaac Isabel Isabella Ivan Jacob Jacqueline James Jamie Jane Janet Janice Jason Javier Jeff Jeffrey Jennifer Jeremy Jerry Jesse Jessica Jesus Jill Joanna Joel John Johnny Jonathan Jose Joseph Joshua Juan Julia Julian Julie Justin
    Karen Karl Kate Katherine Kathleen Kathryn Katie Keith Kenneth Kevin Kimberly Kristen Kristin Kurt Kyle
    Laura Lauren Lawrence Leah Leon Leonard Liam Linda Lisa Logan Louis Louise Lucas Lucy Luis Luke Lydia
    Madison Malcolm Margaret Maria Marie Marilyn Martha Mary Matthew Maya Megan Melissa Mia Michael Michelle Miguel Mitchell Monica Moses
    Nancy Natalie Nathan Nathaniel Neil Nicholas Nicole Noah Nora Norman
    Oliver Olivia Omar Oscar Owen
    Patricia Patrick Paul Paula Pauline Philip Phillip Pierre
    Rachel Raymond Rebecca Reid Richard Ricky Robert Roberto Ronald Rosa Russell Ruth Ryan
    Samantha Samuel Sandra Sara Sarah Scott Sean Sebastian Shane Sharon Sheila Shirley Simon Sophia Stephanie Stephen Steve Steven Stewart Stuart Susan Suzanne
    Tamara Teresa Theodore Theresa Thomas Tim Timothy Tina Todd Tommy Tracy Trevor Tyler
    Valerie Vanessa Veronica Victoria Vince Vincent Vladimir
    Walter Wayne Wendy William Winston Wyatt Zachary Zoe
    Airbnb Alexa Amazon Bluetooth Chipotle Claude Costco Disney Dropbox Ethereum
    Facebook Figma Firefox Gmail Google Grubhub Honda Hulu Instacart Instagram
    Linux Lyft Mastercard Mercedes Microsoft Netflix Nike Nintendo Pepsi Pinterest Porsche Reddit Rolex
    Salesforce Samsung Shopify Siri Snapchat Sony Spotify Starbucks Tesla Toyota Tumblr Ubuntu
    Venmo Walmart Wikipedia Xbox Xcode Zelle
    """

  private static let specialSpellings: [String: String] = [
    // Mixed-case brands, products & acronyms
    "iphone": "iPhone", "ipad": "iPad", "ios": "iOS", "macos": "macOS", "imac": "iMac",
    "airpods": "AirPods", "macbook": "MacBook", "facetime": "FaceTime", "imessage": "iMessage",
    "icloud": "iCloud", "carplay": "CarPlay", "airtag": "AirTag", "airdrop": "AirDrop",
    "homepod": "HomePod", "magsafe": "MagSafe", "ipados": "iPadOS", "watchos": "watchOS",
    "visionos": "visionOS", "testflight": "TestFlight", "chatgpt": "ChatGPT", "openai": "OpenAI",
    "spacex": "SpaceX", "youtube": "YouTube", "github": "GitHub", "linkedin": "LinkedIn",
    "whatsapp": "WhatsApp", "tiktok": "TikTok", "paypal": "PayPal", "doordash": "DoorDash",
    "fedex": "FedEx", "ebay": "eBay", "ikea": "IKEA", "espn": "ESPN",
    "javascript": "JavaScript", "typescript": "TypeScript", "playstation": "PlayStation",
    "wifi": "WiFi", "usa": "USA",
    // Apostrophe brands
    "mcdonalds": "McDonald's", "mcdonald's": "McDonald's",
    "wendys": "Wendy's", "wendy's": "Wendy's",
    "lowes": "Lowe's", "lowe's": "Lowe's",
    // Accented loanwords
    "fiance": "fiancé", "fiancee": "fiancée", "jalapeno": "jalapeño", "saute": "sauté",
    "pinata": "piñata", "touche": "touché", "souffle": "soufflé", "acai": "açaí",
  ]

  /// Combined lowercase lookup for single-word proper nouns, brands, and loanwords.
  static let spellings: [String: String] = {
    var table: [String: String] = [:]
    let words = titleCasedWords.split(whereSeparator: \.isWhitespace)
    table.reserveCapacity(words.count + specialSpellings.count)
    for word in words {
      let text = String(word)
      table[text.lowercased()] = text
    }
    for (key, value) in specialSpellings {
      table[key] = value
    }
    return table
  }()

  /// Unambiguous two-word proper-noun phrases capitalized retroactively on the second word.
  static let phrases: [String: String] = [
    // US states
    "new hampshire": "New Hampshire", "new jersey": "New Jersey", "new mexico": "New Mexico",
    "new york": "New York", "north carolina": "North Carolina", "north dakota": "North Dakota",
    "rhode island": "Rhode Island", "south carolina": "South Carolina", "south dakota": "South Dakota",
    "west virginia": "West Virginia",
    // Cities & regions
    "los angeles": "Los Angeles", "san francisco": "San Francisco", "san diego": "San Diego",
    "san jose": "San Jose", "san antonio": "San Antonio", "las vegas": "Las Vegas",
    "new orleans": "New Orleans", "kansas city": "Kansas City", "el paso": "El Paso",
    "fort worth": "Fort Worth", "santa monica": "Santa Monica", "santa barbara": "Santa Barbara",
    "santa fe": "Santa Fe", "palm springs": "Palm Springs", "palm beach": "Palm Beach",
    "key west": "Key West", "long island": "Long Island", "staten island": "Staten Island",
    "new england": "New England", "bay area": "Bay Area", "silicon valley": "Silicon Valley",
    "hong kong": "Hong Kong", "buenos aires": "Buenos Aires", "mexico city": "Mexico City",
    "cape town": "Cape Town", "tel aviv": "Tel Aviv", "abu dhabi": "Abu Dhabi",
    "kuala lumpur": "Kuala Lumpur", "new delhi": "New Delhi", "sao paulo": "São Paulo",
    // Countries & global regions
    "united states": "United States", "united kingdom": "United Kingdom", "costa rica": "Costa Rica",
    "puerto rico": "Puerto Rico", "south korea": "South Korea", "north korea": "North Korea",
    "new zealand": "New Zealand", "south africa": "South Africa", "saudi arabia": "Saudi Arabia",
    "sri lanka": "Sri Lanka", "dominican republic": "Dominican Republic", "el salvador": "El Salvador",
    "czech republic": "Czech Republic", "ivory coast": "Ivory Coast", "sierra leone": "Sierra Leone",
    "middle east": "Middle East", "latin america": "Latin America", "north america": "North America",
    "south america": "South America", "central america": "Central America",
    "european union": "European Union", "united nations": "United Nations",
    // Landmarks, holidays & culture
    "wall street": "Wall Street", "white house": "White House", "central park": "Central Park",
    "times square": "Times Square", "golden gate": "Golden Gate", "empire state": "Empire State",
    "grand canyon": "Grand Canyon", "mount everest": "Mount Everest", "niagara falls": "Niagara Falls",
    "eiffel tower": "Eiffel Tower", "taj mahal": "Taj Mahal", "supreme court": "Supreme Court",
    "capitol hill": "Capitol Hill", "beverly hills": "Beverly Hills", "star wars": "Star Wars",
    "star trek": "Star Trek", "harry potter": "Harry Potter", "super bowl": "Super Bowl",
    "world cup": "World Cup", "nobel prize": "Nobel Prize", "christmas eve": "Christmas Eve",
    "christmas day": "Christmas Day", "black friday": "Black Friday", "cyber monday": "Cyber Monday",
    "memorial day": "Memorial Day", "labor day": "Labor Day", "veterans day": "Veterans Day",
    "independence day": "Independence Day", "valentines day": "Valentine's Day",
    "valentine's day": "Valentine's Day", "mothers day": "Mother's Day", "mother's day": "Mother's Day",
    "fathers day": "Father's Day", "father's day": "Father's Day", "good friday": "Good Friday",
    "april fools": "April Fools", "earth day": "Earth Day", "boxing day": "Boxing Day",
    // Brands & public figures
    "trader joes": "Trader Joe's", "trader joe's": "Trader Joe's", "whole foods": "Whole Foods",
    "home depot": "Home Depot", "taco bell": "Taco Bell", "burger king": "Burger King",
    "pizza hut": "Pizza Hut", "shake shack": "Shake Shack", "dunkin donuts": "Dunkin' Donuts",
    "panda express": "Panda Express", "papa johns": "Papa John's", "papa john's": "Papa John's",
    "olive garden": "Olive Garden", "wells fargo": "Wells Fargo", "american express": "American Express",
    "goldman sachs": "Goldman Sachs", "morgan stanley": "Morgan Stanley", "coca cola": "Coca-Cola",
    "apple pay": "Apple Pay", "apple tv": "Apple TV", "apple music": "Apple Music",
    "apple watch": "Apple Watch", "app store": "App Store", "google maps": "Google Maps",
    "google docs": "Google Docs", "google drive": "Google Drive", "google chrome": "Google Chrome",
    "visual studio": "Visual Studio", "vision pro": "Vision Pro",
    "tim cook": "Tim Cook", "steve jobs": "Steve Jobs", "elon musk": "Elon Musk",
    "bill gates": "Bill Gates", "jeff bezos": "Jeff Bezos", "mark zuckerberg": "Mark Zuckerberg",
    "sam altman": "Sam Altman", "taylor swift": "Taylor Swift", "barack obama": "Barack Obama",
    "joe biden": "Joe Biden", "donald trump": "Donald Trump", "kamala harris": "Kamala Harris",
    "albert einstein": "Albert Einstein", "isaac newton": "Isaac Newton",
    "william shakespeare": "William Shakespeare",
  ]

  /// First words of multi-word proper-noun phrases (lowercase), used to keep
  /// `previous` eligible for phrase capitalization even when the word is also in Contacts.
  static let phraseStarts: Set<String> = Set(
    phrases.keys.compactMap { $0.split(separator: " ").first.map(String.init) }
  )

  /// Returns the canonical spelling for a lowercase ASCII key, automatically
  /// preserving capitalization on `'s` possessives of known proper nouns.
  static func canonical(for key: String) -> String? {
    if let exact = spellings[key] {
      return exact
    }
    if key.hasSuffix("'s"), let base = spellings[String(key.dropLast(2))] {
      return base + "'s"
    }
    return nil
  }

  /// Returns the canonical spelling for a two-word proper-noun phrase, if any.
  static func phrase(first: String, second: String) -> String? {
    phrases[first + " " + second]
  }
}
