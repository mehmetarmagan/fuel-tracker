class FutureFeatureStatus {
  const FutureFeatureStatus({required this.available, required this.message});

  final bool available;
  final String message;
}

class CommunityRoadAlertService {
  const CommunityRoadAlertService();

  FutureFeatureStatus get status => const FutureFeatureStatus(
    available: false,
    message: 'Topluluk uyarıları henüz kullanılabilir değil.',
  );
}

class CloudSyncService {
  const CloudSyncService();

  FutureFeatureStatus get status => const FutureFeatureStatus(
    available: false,
    message: 'Bulut eşitlemesi henüz yapılandırılmadı.',
  );
}

class PremiumEntitlementService {
  const PremiumEntitlementService();

  FutureFeatureStatus get status => const FutureFeatureStatus(
    available: false,
    message: 'Ücretli özellik veya abonelik şu anda etkin değil.',
  );
}
