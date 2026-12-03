# FuelTracker

Türkiye araç kataloğu, yakıt ve sürüş takibi, rota planlama, sabit radar ve hız limiti uyarıları, kurye modu ile Android yüzen baloncuk (overlay) desteği sunan Flutter uygulaması.

## Öne Çıkan Özellikler
- **Araç ve Yakıt Yönetimi:** Türkiye araç kataloğundan seçim veya özel araç ekleme; şehir içi/şehir dışı tüketim değerleri, OPET canlı fiyat çekme ve manuel/önbellek fiyat desteği.
- **Sürüş ve Telemetri:** GPS hız/mesafe/süre takibi, rölanti ve uzun yol tüketim hesabı, otomatik sürüş tetikleyicileri (Bluetooth ve hız), kurye modu (paket sayacı ve favori merkeze hızlı dönüş) ve Android yüzen baloncuk.
- **Harita, Rota ve Radar:** `google_maps_flutter` harita katmanı, Türkiye odaklı yer arama ve rota çizimi, sabit radar uyarıları ve hız limiti takibi.
- **Geçmiş, Özet ve CSV Dışa Aktarım:** SQLite yerel kayıtları, dönem bazlı Yakıt & Özet ekranı (onaylı sıfırlama ile), filtreleme ve filtrelenmiş sürüş kayıtlarını CSV olarak paylaşma.
- **3. Faz Hazırlık Altyapısı:** Topluluk uyarıları, bulut eşitleme ve premium özellikler için mevcut yerel akışı bozmayan ve aktif olmadıkları açıkça belirtilen iskelet servisler.

## Google Maps API Anahtarı ve APK Oluşturma
Google Maps harita katmanının çalışması için **Maps SDK for Android** etkin ve uygulamanın paket adı ile imzalama sertifikasına kısıtlanmış bir `GOOGLE_MAPS_API_KEY` gerekir. Anahtarı kaynak koda (`git`) eklemeyin.

### 1. Hızlı Test APK (Debug)
```bash
flutter build apk --debug
