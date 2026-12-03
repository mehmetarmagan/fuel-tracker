import 'package:flutter/material.dart';

enum LegalInformationKind { radar, accuracy, kvkk, privacy, terms }

class LegalInformationScreen extends StatelessWidget {
  const LegalInformationScreen({super.key, required this.kind});

  final LegalInformationKind kind;

  static const _accent = Color(0xFF648C68);

  String get _title => switch (kind) {
    LegalInformationKind.radar => 'Radar nasıl takip edilir?',
    LegalInformationKind.accuracy => 'Kesinlik ve sorumluluk',
    LegalInformationKind.kvkk => 'KVKK aydınlatma metni',
    LegalInformationKind.privacy => 'Gizlilik politikası',
    LegalInformationKind.terms => 'Kullanım koşulları',
  };

  List<(String, String)> get _sections => switch (kind) {
    LegalInformationKind.radar => const [
      (
        'Çalışma şekli',
        'Uygulama, uygulama içindeki kayıtlı sabit radar noktalarını GPS '
            'konumunuzla karşılaştırır. Bir noktaya yaklaşınca mesafe uyarısı '
            'gösterir. Rota oluşturduğunuzda rota geometrisine yakın kayıtlı '
            'noktalar haritada işaretlenebilir. Bu özellik canlı radar ağı veya '
            'resmî kurum verisi değildir.',
      ),
      (
        'Hız sınırı',
        'Hız sınırı bilgisi yol verisi kaynağında bulunabildiği ölçüde '
            'gösterilir; güncelliği ve doğruluğu garanti edilmez.',
      ),
    ],
    LegalInformationKind.accuracy => const [
      (
        'Önemli uyarı',
        'Harita, konum, hız sınırı, radar konumu, rota süresi ve mesafesi ile '
            'yakıt tüketimi ve maliyet tahminleri yaklaşık değerlerdir; '
            'hiçbirinin %100 doğru veya güncel olduğu garanti edilmez. GPS, '
            'harita sağlayıcısı, yol koşulları, trafik ve yakıt fiyatlarındaki '
            'değişiklikler sonuçları etkileyebilir.',
      ),
      (
        'Sürücü sorumluluğu',
        'Trafik işaretlerine, hız sınırlarına ve yürürlükteki mevzuata uymak '
            'sürücünün sorumluluğundadır. Uygulamayı kullanmak sürüş '
            'dikkatinizi dağıtmamalı; arayüzü yalnızca güvenli ve uygun '
            'koşullarda kullanın.',
      ),
    ],
    LegalInformationKind.kvkk => const [
      (
        'İşlenen bilgiler',
        'Uygulama; sürüş sırasında konum, hız, süre, mesafe, araç ve yakıt '
            'tüketimi bilgilerini sürüş hesabını ve isteğe bağlı geçmiş '
            'kaydını oluşturmak için işler. Yer arama ve rota istekleri, '
            'kullanılan sorgu ile ilgili koordinatları harita/arama '
            'sağlayıcılarına iletebilir.',
      ),
      (
        'Saklama ve kontrol',
        'Sürüş geçmişi ve araç tercihleri bu uygulama kurulumundaki yerel '
            'veritabanında saklanır. İzinleri cihaz ayarlarından dilediğiniz '
            'zaman değiştirebilir, uygulama verilerini silerek yerel kayıtları '
            'kaldırabilirsiniz. Arka plan konumu yalnızca sürüş takibi için '
            'kullanılır.',
      ),
      (
        'Başvuru',
        'Bu metin uygulama içi bilgilendirme amacı taşır. Veri sorumlusu ve '
            'KVKK kapsamındaki resmî başvuru iletişim bilgileri yayın öncesi '
            'uygulama sahibi tarafından tamamlanmalıdır.',
      ),
    ],
    LegalInformationKind.privacy => const [
      (
        'Veri kullanımı',
        'Konum ve sürüş verileri harita üzerinde konumunuzu göstermek, '
            'mesafe/hız ve yaklaşık yakıt maliyeti hesaplamak ve seçiminize '
            'bağlı sürüş geçmişi oluşturmak için kullanılır.',
      ),
      (
        'Üçüncü taraf servisler',
        'Harita karoları, Photon/Nominatim yer arama, OSRM rota ve OPET fiyat '
            'istekleri ilgili hizmet sağlayıcılarına ağ isteği gönderebilir. '
            'Bu hizmetlerin kendi gizlilik ve kullanım koşulları geçerlidir.',
      ),
      (
        'Yerel kayıt',
        'Araç ayarları ve yolculuk kayıtları varsayılan olarak cihaz üzerinde '
            'saklanır; bu sürümde kullanıcı hesabı veya sunucuya sürüş geçmişi '
            'eşitlemesi yoktur.',
      ),
    ],
    LegalInformationKind.terms => const [
      (
        'Kabul edilebilir kullanım',
        'Uygulamayı güvenli sürüşü destekleyecek şekilde ve yürürlükteki '
            'mevzuata uygun kullanın. Sürüş sırasında telefonu elle kullanmayın.',
      ),
      (
        'Bilgi ve hizmetler',
        'Uygulama üçüncü taraf harita ve fiyat verilerine dayanır. Hizmetlerin '
            'kesintisizliği, verilerin doğruluğu veya belirli bir amaca uygunluğu '
            'garanti edilmez. Uygulama resmî radar/hız denetimi veya navigasyon '
            'sistemi yerine geçmez.',
      ),
    ],
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(_title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 30),
        children: [
          for (final section in _sections)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(17),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(17),
                border: Border.all(color: theme.colorScheme.outline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    section.$1,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: _accent,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 9),
                  Text(
                    section.$2,
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                  ),
                ],
              ),
            ),
          if (kind == LegalInformationKind.kvkk)
            Text(
              'Bu taslak, uygulama sahibinin yayın öncesi hukuki incelemesi ve '
              'iletişim/veri sorumlusu bilgilerinin eklenmesi için hazırlanmıştır.',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}
