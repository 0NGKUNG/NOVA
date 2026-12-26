.pragma library

// Local offline Thai + Global holiday table (zero network, 0ms lookup).
// Fixed annual dates use "MM-DD"; lunar Thai Buddhist dates use "YYYY-MM-DD".

var ANNUAL = {
    "01-01": { name: "New Year's Day",            isPublic: true  },
    "02-14": { name: "Valentine's Day",           isPublic: false },
    "04-06": { name: "Chakri Memorial Day",       isPublic: true  },
    "04-13": { name: "Songkran Festival",         isPublic: true  },
    "04-14": { name: "Songkran Festival",         isPublic: true  },
    "04-15": { name: "Songkran Festival",         isPublic: true  },
    "05-01": { name: "National Labour Day",       isPublic: true  },
    "05-04": { name: "Coronation Day",            isPublic: true  },
    "06-03": { name: "Queen Suthida's Birthday",  isPublic: true  },
    "07-28": { name: "King's Birthday",           isPublic: true  },
    "08-12": { name: "Mother's Day",              isPublic: true  },
    "10-13": { name: "King Rama IX Memorial Day", isPublic: true  },
    "10-23": { name: "Chulalongkorn Day",         isPublic: true  },
    "10-31": { name: "Halloween",                 isPublic: false },
    "12-05": { name: "Father's Day",              isPublic: true  },
    "12-10": { name: "Constitution Day",          isPublic: true  },
    "12-25": { name: "Christmas Day",             isPublic: false },
    "12-31": { name: "New Year's Eve",            isPublic: true  }
};

var DATED = {
    // 2026 Thai Buddhist lunar holidays
    "2026-03-03": { name: "Makha Bucha Day",     isPublic: true },
    "2026-05-31": { name: "Visakha Bucha Day",   isPublic: true },
    "2026-06-01": { name: "Visakha Bucha (Sub)", isPublic: true },
    "2026-07-29": { name: "Asalha Bucha Day",    isPublic: true },
    "2026-07-30": { name: "Buddhist Lent Day",   isPublic: true },

    // 2027 Thai Buddhist lunar holidays (fixed Buddhist Lent Day + Sub day)
    "2027-02-21": { name: "Makha Bucha Day",     isPublic: true },
    "2027-02-22": { name: "Makha Bucha (Sub)",   isPublic: true },
    "2027-05-20": { name: "Visakha Bucha Day",   isPublic: true },
    "2027-07-18": { name: "Asalha Bucha Day",    isPublic: true },
    "2027-07-19": { name: "Buddhist Lent Day",   isPublic: true },
    "2027-07-20": { name: "Asalha Bucha (Sub)",  isPublic: true },

    // 2028 Thai Buddhist lunar holidays
    "2028-02-09": { name: "Makha Bucha Day",     isPublic: true },
    "2028-05-08": { name: "Visakha Bucha Day",   isPublic: true },
    "2028-07-06": { name: "Asalha Bucha Day",    isPublic: true },
    "2028-07-07": { name: "Buddhist Lent Day",   isPublic: true },

    // 2029 Thai Buddhist lunar holidays
    "2029-02-27": { name: "Makha Bucha Day",     isPublic: true },
    "2029-05-26": { name: "Visakha Bucha Day",   isPublic: true },
    "2029-05-28": { name: "Visakha Bucha (Sub)", isPublic: true },
    "2029-07-24": { name: "Asalha Bucha Day",    isPublic: true },
    "2029-07-25": { name: "Buddhist Lent Day",   isPublic: true },

    // 2030 Thai Buddhist lunar holidays
    "2030-02-17": { name: "Makha Bucha Day",     isPublic: true },
    "2030-02-18": { name: "Makha Bucha (Sub)",   isPublic: true },
    "2030-05-16": { name: "Visakha Bucha Day",   isPublic: true },
    "2030-07-14": { name: "Asalha Bucha Day",    isPublic: true },
    "2030-07-15": { name: "Buddhist Lent Day",   isPublic: true },
    "2030-07-16": { name: "Asalha Bucha (Sub)",  isPublic: true }
};

function getHoliday(dateKey) {
    var k = String(dateKey || "");
    if (DATED[k]) return DATED[k];
    var md = k.length >= 10 ? k.slice(5, 10) : "";
    if (md && ANNUAL[md]) return ANNUAL[md];
    return null;
}
