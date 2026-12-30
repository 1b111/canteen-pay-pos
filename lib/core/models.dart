// Plain data classes shared by the live app and the PC preview.

double _num(Object? v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v) ?? 0;
  return 0;
}

String _str(Object? v) => v == null ? '' : v.toString();

class Student {
  final String id;
  final String fullName;
  final String className;
  final String schoolID;
  final String schoolName;

  /// Where the student studies now. Differs from [schoolID] after a transfer.
  final String currentSchoolID;
  final String currentSchoolName;

  /// The short number printed on the card face ("0007"), unique per school.
  final String nickID;

  /// The chip number of the RFID card linked to this student, '' if none.
  final String cardUID;
  final double balance;

  /// Base64 fingerprint template, '' when the student is not enrolled.
  final String template;

  const Student({
    required this.id,
    required this.fullName,
    this.className = '',
    this.schoolID = '',
    this.schoolName = '',
    this.currentSchoolID = '',
    this.currentSchoolName = '',
    this.nickID = '',
    this.cardUID = '',
    this.balance = 0,
    this.template = '',
  });

  bool get enrolled => template.isNotEmpty;
  bool get hasCard => cardUID.isNotEmpty;
  String get displayClass => className.isEmpty ? '—' : className;

  /// The school the vendor should compare against.
  String get activeSchoolID =>
      currentSchoolID.isNotEmpty ? currentSchoolID : schoolID;
  String get activeSchoolName =>
      currentSchoolName.isNotEmpty ? currentSchoolName : schoolName;

  factory Student.fromMap(String key, Map<Object?, Object?> m) {
    final full = _str(m['fullName']).trim();
    final built = [
      m['firstName'],
      m['otherNames'],
      m['lastName'],
    ].map(_str).where((p) => p.trim().isNotEmpty).join(' ');
    return Student(
      id: _str(m['id']).isEmpty ? key : _str(m['id']),
      fullName: full.isNotEmpty ? full : (built.isNotEmpty ? built : key),
      className: _str(m['className']),
      schoolID: _str(m['schoolID']),
      schoolName: _str(m['schoolName']),
      currentSchoolID: _str(m['currentSchoolID']),
      currentSchoolName: _str(m['currentSchoolName']),
      nickID: _str(m['nickID']),
      cardUID: _str(m['cardUID']),
      balance: _num(m['Balance']),
      template: _str(m['fingerprintTemplate']).trim(),
    );
  }

  /// Only what the till needs. A student's purchase history is never stored
  /// on the device.
  Map<String, Object?> toMap() => {
    'id': id,
    'fullName': fullName,
    'className': className,
    'schoolID': schoolID,
    'schoolName': schoolName,
    'currentSchoolID': currentSchoolID,
    'currentSchoolName': currentSchoolName,
    'nickID': nickID,
    'cardUID': cardUID,
    'Balance': balance,
    'fingerprintTemplate': template,
  };

  Student copyWith({double? balance, String? template, String? cardUID}) =>
      Student(
        id: id,
        fullName: fullName,
        className: className,
        schoolID: schoolID,
        schoolName: schoolName,
        currentSchoolID: currentSchoolID,
        currentSchoolName: currentSchoolName,
        nickID: nickID,
        cardUID: cardUID ?? this.cardUID,
        balance: balance ?? this.balance,
        template: template ?? this.template,
      );
}

/// A point on the map, as the portal saves it at Schools/{id}/gps.
class GeoFix {
  final double lat;
  final double lng;

  /// Metres, as the device reported it; 0 when unknown.
  final double accuracy;

  /// When it was taken (milliseconds), and by whom (agent ID or "portal").
  final int setAt;
  final String setBy;

  const GeoFix({
    required this.lat,
    required this.lng,
    this.accuracy = 0,
    this.setAt = 0,
    this.setBy = '',
  });

  static GeoFix? fromMap(Object? v) {
    if (v is! Map) return null;
    final lat = _num(v['lat']).toDouble(), lng = _num(v['lng']).toDouble();
    if (lat == 0 && lng == 0) return null;
    return GeoFix(
      lat: lat,
      lng: lng,
      accuracy: _num(v['accuracy']).toDouble(),
      setAt: _num(v['setAt']).toInt(),
      setBy: _str(v['setBy']),
    );
  }
}

class School {
  final String id;
  final String name;
  final String type;
  final String location;
  final int studentCount;

  /// Region, sub-region and district as picked on the portal or by a field
  /// agent; empty until someone sets them.
  final String region;
  final String subRegion;
  final String district;
  final GeoFix? gps;

  const School({
    required this.id,
    required this.name,
    this.type = '',
    this.location = '',
    this.studentCount = 0,
    this.region = '',
    this.subRegion = '',
    this.district = '',
    this.gps,
  });

  bool get hasLocation => gps != null;

  /// "Wakiso · Buganda South", or the old free-text location.
  String get placeLabel => district.isNotEmpty
      ? [
          district,
          if (subRegion != district) subRegion,
        ].where((s) => s.isNotEmpty).join(' · ')
      : location;

  School copyWith({
    String? region,
    String? subRegion,
    String? district,
    GeoFix? gps,
  }) => School(
    id: id,
    name: name,
    type: type,
    location: district ?? location,
    studentCount: studentCount,
    region: region ?? this.region,
    subRegion: subRegion ?? this.subRegion,
    district: district ?? this.district,
    gps: gps ?? this.gps,
  );

  factory School.fromMap(String key, Map<Object?, Object?> m) => School(
    id: key,
    name: _str(m['name']),
    type: _str(m['type']),
    location: _str(m['location']).isNotEmpty
        ? _str(m['location'])
        : _str(m['address']),
    studentCount: _num(m['studentCount']).toInt(),
    region: _str(m['region']),
    subRegion: _str(m['subRegion']),
    district: _str(m['district']),
    gps: GeoFix.fromMap(m['gps']),
  );
}

class Txn {
  static const purchase = 'Purchase';
  static const withdrawal = 'Withdrawal';
  static const completed = 'completed';
  static const failed = 'failed';
  static const refFingerprint = 'Fingerprint';
  static const refCard = 'Card';

  final String id;
  final int timestamp;
  final String date;
  final String studentID;
  final String studentName;
  final String type;
  final double amount;
  final double charge;
  final String status;
  final String ref;
  final String paidContact;

  /// The attendant who made this sale or withdrawal; '' when the vendor did.
  final String attendantID;
  final String attendantName;

  /// The student is enrolled at another school and bought here as a visitor.
  final bool visitor;

  /// Cash handed over at the till (a cash deposit or a cash withdrawal).
  final bool cash;

  const Txn({
    required this.id,
    required this.timestamp,
    this.date = '',
    this.studentID = '',
    this.studentName = '',
    required this.type,
    required this.amount,
    this.charge = 0,
    required this.status,
    this.ref = '',
    this.paidContact = '',
    this.attendantID = '',
    this.attendantName = '',
    this.visitor = false,
    this.cash = false,
  });

  static const deposit = 'Deposit';
  static const cashWithdrawal = 'CashWithdrawal';

  /// The vendor's own payout to their phone.
  bool get isWithdrawal => type == withdrawal;
  bool get isCompleted => status == completed;

  /// A student put cash on their account at this till (vendor's balance down).
  bool get isCashDeposit => type == deposit;

  /// A student took cash at this till (vendor's balance up).
  bool get isCashWithdrawal => type == cashWithdrawal;

  factory Txn.fromMap(String key, Map<Object?, Object?> m) => Txn(
    id: _str(m['id']).isEmpty ? key : _str(m['id']),
    timestamp: _num(m['timestamp']).toInt(),
    date: _str(m['date']),
    studentID: _str(m['studentID']),
    studentName: _str(m['studentName']),
    type: _str(m['type']),
    amount: _num(m['amount']),
    charge: _num(m['chargeAmount']),
    status: _str(m['status']),
    ref: _str(m['ref']),
    paidContact: _str(m['paidContact']),
    attendantID: _str(m['attendantID']),
    attendantName: _str(m['attendantName']),
    visitor: m['visitor'] == true,
    cash: m['cash'] == true,
  );
}

enum Role { vendor, agent }

/// The kind of account a till belongs to, as the office saved it at
/// Vendors/{id}/kind: '' (or "vendor") sells; "bursar" only takes and gives
/// students cash.
String accountKind(Object? v) {
  final k = _str(v).trim().toLowerCase();
  return k == Session.bursar ? Session.bursar : '';
}

/// What the till is doing with the amount typed: a sale, or cash for a
/// student (in or out).
enum SaleKind { sale, cashDeposit, cashWithdraw }

class Session {
  final Role role;
  final String contact;
  final String vendorID;
  final String vendorName;
  final String schoolID;
  final String schoolName;
  final String agentID;
  final String agentName;

  /// Set when an attendant is working this vendor's till, '' when it is the
  /// vendor. An attendant sees only their own sales; the money is the
  /// vendor's, and withdrawals still go to the vendor's own number.
  final String attendantID;
  final String attendantName;

  /// '' for a vendor, [bursar] for a school bursar's account. A bursar's
  /// till never sells: it only puts cash on students' accounts and gives
  /// cash out of them. Signing in and withdrawing work as for a vendor.
  final String kind;
  static const bursar = 'bursar';

  const Session.vendor({
    required this.contact,
    required this.vendorID,
    required this.vendorName,
    required this.schoolID,
    required this.schoolName,
    this.attendantID = '',
    this.attendantName = '',
    this.kind = '',
  }) : role = Role.vendor,
       agentID = '',
       agentName = '';

  const Session.agent({
    required this.contact,
    required this.agentID,
    required this.agentName,
  }) : role = Role.agent,
       vendorID = '',
       vendorName = '',
       schoolID = '',
       schoolName = '',
       attendantID = '',
       attendantName = '',
       kind = '';

  bool get isVendor => role == Role.vendor;
  bool get isAttendant => attendantID.isNotEmpty;
  bool get isBursar => kind == bursar;

  /// What the account's owner is called on screen.
  String get ownerWord => isBursar ? 'bursar' : 'vendor';

  /// The same till, for an account whose kind the office has changed.
  Session withKind(String kind) => Session.vendor(
    contact: contact,
    vendorID: vendorID,
    vendorName: vendorName,
    schoolID: schoolID,
    schoolName: schoolName,
    attendantID: attendantID,
    attendantName: attendantName,
    kind: kind,
  );

  /// Whether this signed-in person should see a transaction: the vendor sees
  /// everything on the account, an attendant only what they did.
  bool sees(Txn t) => !isAttendant || t.attendantID == attendantID;

  Map<String, String> toMap() => {
    'role': isVendor ? 'VENDOR' : 'AGENT',
    'contact': contact,
    'vendorID': vendorID,
    'vendorName': vendorName,
    'schoolID': schoolID,
    'schoolName': schoolName,
    'agentID': agentID,
    'agentName': agentName,
    'attendantID': attendantID,
    'attendantName': attendantName,
    'kind': kind,
  };

  static Session? fromMap(Map<String, String> m) {
    final role = m['role'];
    if (role == 'VENDOR') {
      return Session.vendor(
        contact: m['contact'] ?? '',
        vendorID: m['vendorID'] ?? '',
        vendorName: m['vendorName'] ?? '',
        schoolID: m['schoolID'] ?? '',
        schoolName: m['schoolName'] ?? '',
        attendantID: m['attendantID'] ?? '',
        attendantName: m['attendantName'] ?? '',
        kind: accountKind(m['kind']),
      );
    }
    if (role == 'AGENT') {
      return Session.agent(
        contact: m['contact'] ?? '',
        agentID: m['agentID'] ?? '',
        agentName: m['agentName'] ?? '',
      );
    }
    return null;
  }
}

/// The vendor's own record: where withdrawals go, and how much is available.
class VendorAccount {
  final double balance;

  /// The number saved against this vendor by the office. Withdrawals are paid
  /// to this number and nowhere else; the app has no way to change it.
  final String contact;
  final String name;

  /// As [Session.kind]; null while the record has not been read.
  final String? kind;
  const VendorAccount({
    this.balance = 0,
    this.contact = '',
    this.name = '',
    this.kind,
  });
}

class ChargePreview {
  final double totalCharge;
  final double totalPayable;
  const ChargePreview({required this.totalCharge, required this.totalPayable});
}

class PurchaseResult {
  final String transactionId;
  final double newBalance;
  final double totalCharge;
  final double totalDeducted;

  /// The attendant the server wrote on the record; '' from a server that does
  /// not know about attendants yet (the app then adds it itself).
  final String attendantID;

  /// The server marked this a visitor sale.
  final bool visitor;
  const PurchaseResult({
    required this.transactionId,
    required this.newBalance,
    required this.totalCharge,
    required this.totalDeducted,
    this.attendantID = '',
    this.visitor = false,
  });

  factory PurchaseResult.fromJson(Map<String, dynamic> j, double amount) =>
      PurchaseResult(
        transactionId: _str(j['transactionId']),
        newBalance: _num(j['newBalance']),
        totalCharge: _num(j['totalCharge']),
        totalDeducted: j['totalDeducted'] == null
            ? amount
            : _num(j['totalDeducted']),
        attendantID: _str(j['attendantID']),
        visitor: j['visitor'] == true,
      );
}

class WithdrawResult {
  final String transactionId;
  final double newBalance;
  final double totalCharge;
  final String paidContact;
  final String paidName;

  /// As on [PurchaseResult].
  final String attendantID;
  const WithdrawResult({
    required this.transactionId,
    required this.newBalance,
    required this.totalCharge,
    this.paidContact = '',
    this.paidName = '',
    this.attendantID = '',
  });

  factory WithdrawResult.fromJson(Map<String, dynamic> j) => WithdrawResult(
    transactionId: _str(j['transactionId']),
    newBalance: _num(j['newBalance']),
    totalCharge: _num(j['totalCharge']),
    paidContact: _str(j['paidContact']),
    paidName: _str(j['paidName']),
    attendantID: _str(j['attendantID']),
  );
}

/// A person who works a vendor's till with their own phone.
class Attendant {
  final String id;
  final String fullName;
  final String contact;
  final bool active;
  const Attendant({
    required this.id,
    required this.fullName,
    required this.contact,
    this.active = true,
  });
}

/// One enrolled fingerprint from any school, for recognising a student who is
/// not on this school's list (a visitor, or one who has just moved here).
class KnownFinger {
  final String schoolID;
  final String template;
  const KnownFinger(this.schoolID, this.template);
}

/// What the office has published about the newest build of this app.
class UpdateInfo {
  final String latest;
  final String minSupported;
  final String apkUrl;
  final String message;
  const UpdateInfo({
    this.latest = '',
    this.minSupported = '',
    this.apkUrl = '',
    this.message = '',
  });

  factory UpdateInfo.fromMap(Map<Object?, Object?> m) => UpdateInfo(
    latest: _str(m['latest']).trim(),
    minSupported: _str(m['minSupported']).trim(),
    apkUrl: _str(m['apkUrl']).trim(),
    message: _str(m['message']).trim(),
  );
}

/// A failure with a message that is safe to show to the vendor as it is.
class AppError implements Exception {
  final String message;

  /// True when the request may or may not have reached the server, so the
  /// outcome is unknown. A sale in this state must never be re-sent blindly.
  final bool uncertain;

  /// Extra fields the server sent with a refusal (for example a spending limit).
  final Map<String, dynamic> details;
  const AppError(
    this.message, {
    this.uncertain = false,
    this.details = const {},
  });

  @override
  String toString() => message;
}
