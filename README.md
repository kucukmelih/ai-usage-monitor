# AI Usage Monitor

macOS 14 ve üstünde çalışan SwiftUI menü çubuğu uygulaması. Ek paket gerektirmez.

## Kullanım

- Menü çubuğundaki gösterge simgesi paneli açar. Raptiye, paneli sağ üstte tutar. Esc paneli gizler.
- Bir limit satırı geçmişini açar. Grafik düğmesiyle genel görünüme dönebilirsiniz.
- Ok düğmesi verileri yeniler. Uyanıkken yaklaşık iki dakikada bir otomatik sorgu yapılır. Mac uykudan çıkınca veriler yeniden istenir.
- Üç nokta menüsünden oturum açılışında çalışmayı değiştirebilir, bildirim ayarlarını açabilir veya uygulamadan çıkabilirsiniz. macOS izin isterse Sistem Ayarları’ndan onaylayın.

## Veri kaynakları

| Servis | Erişim |
| --- | --- |
| Claude Code | Anahtar Zinciri’ndeki mevcut Claude Code oturumuyla Anthropic’in [OAuth kullanım uç noktası](https://github.com/steipete/CodexBar/blob/main/docs/claude.md). Bu arayüz değişebilir. Oturumun süresi dolduğunda Claude Code’u açarak oturumu yenileyin. |
| Google Antigravity | [agy usage](https://antigravity.google/docs/cli/commands/usage/) komutunun JSON çıktısı. Aynı kotayı paylaşan modeller birlikte listelenir. |
| OpenAI Codex | [Codex app-server](https://developers.openai.com/codex/app-server/) üzerinden account/rateLimits/read çağrısı. |

Servisler ayrı ayrı güncellenir. Yalnızca sağlayıcının döndürdüğü limitler görünür. Bağlantı hatasında önceki başarılı değerler eski veri olarak işaretlenir. Kota sorguları için internet gerekir. Uygulamanın ayrı sunucusu yoktur. Uygulama parolaları veya erişim anahtarlarını diske yazmaz. CLI araçları kendi oturumlarını yönetir.

## Geçmiş ve bildirimler

Veriler yerel olarak `~/Library/Application Support/AI Usage Monitor/history.sqlite` dosyasına kaydedilir. Başlangıç değeri, değişimler ve yaklaşık on dakikada bir ara ölçümler samples tablosuna yazılır. Önceki yenilenme zamanı geçip yeni dönem gözlendiğinde resets tablosuna kayıt düşülür. alerts tablosu aynı dönemde aynı eşikten tekrar bildirim gelmesini engeller. Tek ölçümde birkaç eşik geçilirse en yüksek eşik için tek bildirim gönderilir.

Grafikler bugünü, pazartesiden başlayan haftayı ve takvim ayını gösterir. Artışlar gözlendikleri saate veya güne kaydedilir. Uygulamanın çalışmadığı zamandaki tüketimin tam saati ve arada kaçırılan dönemler bilinemez. Birden fazla dönemde toplam artış 100 yüzde puanı aşabilir. Aynı Mac kullanıcısında servis hesabı değiştirilirse aynı adlı kotaların geçmişi birleşir.

Tükenme hesabı son bir saat ve mevcut dönem içindeki en eski ölçümden itibaren ortalama artışı kullanır. En az beş dakika ve pozitif artış gerekir. Yenilenmeden önce tükenme beklenmiyorsa tahmin görünmez.

## Derleme

Xcode komut satırı araçlarıyla proje klasöründe çalıştırın. Mevcut kopyayı güncellemeden önce uygulama menüsünden çıkın.

```sh
./build.sh "$HOME/Applications/AI Usage Monitor.app"
open "$HOME/Applications/AI Usage Monitor.app"
```

Betik yerel mimari için optimize edilmiş, ad hoc imzalı bir paket üretir. Parametre verilmezse çıktı build klasörüne yazılır.

## Test

```sh
swiftc Sources/Quota.swift Sources/History.swift Tests/HistoryTests.swift -o /tmp/aiusage-tests
/tmp/aiusage-tests
```

Testler bellekte ayrı bir SQLite veritabanı kullanır.
