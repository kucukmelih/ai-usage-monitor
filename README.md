# AI Usage Monitor

macOS 14 ve üstünde çalışan SwiftUI menü çubuğu uygulaması. Ek paket gerektirmez.

## Kullanım

- Menü çubuğunda ortasında kare bulunan iki parçalı simgeye tıklayın. Paneli gizlemek için Esc’ye basın.
- **Kullanım** sekmesinde her satır bir limiti gösterir. On dilim ve yanındaki yüzde kalan hakkı gösterir; sütun başlığındaki **Kalan** düğmesi ikisini de **Kullanılan** değerine çevirir. Seçim hatırlanır. Sağda yenilenmeye kalan süre yer alır. Tam yenilenme tarihini ve saatini görmek için imleci satırın üzerine getirin.
- %10 veya daha az hak kaldığında uyarı görünür. Güncel veri alınamadığında eski değerler işaretlenir.
- En altta son başarılı güncellemeyi görürsünüz. Her servisin güncelleme saatini görmek için imleci bu satırın üzerine getirin. Uzun listeleri kaydırabilirsiniz.
- **Ekip** sekmesinde ekip modunu açıp kapatabilir, Claude veya Codex sohbetleri için her rolün modelini ve düşünme düzeyini seçebilirsiniz. Son üç işin yanında yer alan klasör menüsünden ekip modunun dışında kalacak klasörleri belirleyebilirsiniz.
- Yenile düğmesi veya ⌘R verileri günceller. Uyanıkken Codex ve Antigravity yaklaşık iki, Claude yaklaşık altı dakikada bir sorgulanır. Mac uykudan çıkınca veriler yeniden istenir.
- **Yerel** sekmesi Qwen4'ü yönetir (aşağıda).
- Üç nokta menüsünden paneli üstte sabit tutabilir, Antigravity’yi gösterebilir, oturum açılışında çalışmayı değiştirebilir, bildirim ayarlarını açabilir veya uygulamadan çıkabilirsiniz. macOS izin isterse Sistem Ayarları’ndan onaylayın.

## Veri kaynakları

| Servis | Erişim |
| --- | --- |
| Claude Code | Anahtar Zinciri’ndeki mevcut Claude Code oturumuyla Anthropic’in [OAuth kullanım uç noktası](https://github.com/steipete/CodexBar/blob/main/docs/claude.md). Bu arayüz değişebilir. Oturumun süresi dolduğunda Claude Code’u açarak oturumu yenileyin. |
| Google Antigravity | [agy usage](https://antigravity.google/docs/cli/commands/usage/) komutunun JSON çıktısı. Aynı kotayı paylaşan modeller birlikte listelenir. |
| OpenAI Codex | [Codex app-server](https://developers.openai.com/codex/app-server/) üzerinden account/rateLimits/read çağrısı. |

Codex başlığının yanında kullanılabilir sıfırlama hakkı sayısı görünür. [Planınızda hangi limitleri yenilediğini](https://help.openai.com/en/articles/20001498) ve varsa en yakın son kullanma tarihini görmek için imleci sayının üzerine getirin. Uygulama bu hakkı kullanmaz.

Antigravity varsayılan olarak kapalıdır; gösterilmez ve sorgulanmaz. Üç nokta menüsündeki “Antigravity’yi göster” ile açılır. Kapalıyken geçmişi silinmez, yeni ölçüm kaydedilmez.

Servisler ayrı ayrı güncellenir. Yalnızca sağlayıcının döndürdüğü limitler görünür. Bağlantı hatasında önceki başarılı değerler eski veri olarak işaretlenir. Claude sorgu sınırı (429) verirse sunucunun istediği süre, en az 10 dakika beklenir. Sınır sürerse bekleme 20, 40 ve 60 dakikaya çıkar. Bu sırada elle yenileme Claude’u sorgulamaz. Son değerler 30 dakikadan eskiyse uyarı görünür. Kota sorguları için internet gerekir. Uygulamanın ayrı sunucusu yoktur. Uygulama parolaları veya erişim anahtarlarını diske yazmaz. CLI araçları kendi oturumlarını yönetir.

## Geçmiş ve bildirimler

Veriler yerel olarak `~/Library/Application Support/AI Usage Monitor/history.sqlite` dosyasına kaydedilir. Başlangıç değeri, değişimler ve yaklaşık on dakikada bir ara ölçümler samples tablosuna yazılır. Önceki yenilenme zamanı geçip yeni dönem gözlendiğinde resets tablosuna kayıt düşülür. alerts tablosu aynı dönemde aynı eşikten tekrar bildirim gelmesini engeller. Tek ölçümde birkaç eşik geçilirse en yüksek eşik için tek bildirim gönderilir.

Geçmiş, bildirimler için tutulur; ayrı bir geçmiş ekranı yoktur. Aynı Mac kullanıcısında servis hesabı değiştirilirse aynı adlı kotaların geçmişi birleşir.

## Roller (ekip modu)

Ekip sekmesinde Claude ve Codex panelleri için ayrı ayrı planlayan (beyin), kodu yazan (kodlayıcı) ve isteğe bağlı kontrol eden model seçilir; her rolün modeli ve reasoning seviyesi elle atanır. Kodlayıcı ve kontrolcü iki araçtan herhangi birinin modeli olabilir (örneğin GPT-6.3-Astra beyin, GPT-6-Luna kodlayıcı). Mod açıkken VS Code'daki yeni Claude Code ve Codex sohbetleri kod işlerini kodlayıcıya kendiliğinden verir. AI Usage Monitor'ün açık olması gerekmez.

- Kodlayıcı ve kontrolcü değişikliği bir sonraki işte, beyin ve aç/kapat değişikliği yeni sohbette geçerli olur. Ekran bunu hatırlatır.
- Mesajda "kendin yap" geçerse o mesajdaki işi beyin yazar. Markdown dosyalarını her zaman yazabilir.
- Beynin dosya düzenleme araçları engellenir. Terminal komutuyla yazması yalnızca talimatla sınırlanır.
- Kodlayıcı yalnızca proje klasörüne yazabilen bir sandbox içinde, onay sormadan çalışır. Kullanıcı düzeyindeki hook, skill ve MCP sunucularını yüklemez. Her projede aynı anda tek kodlama işi yürür; bir iş en çok 45 dakika sürer.
- Kontrolcü salt okunur çalışır ve commitlenmemiş değişikliklere bakar.

Mod ilk açıldığında `Bridge/ekip.py`, `~/Library/Application Support/AI Usage Monitor` klasörüne kopyalanır. `~/.claude/settings.json` ve `~/.codex/hooks.json` dosyalarına hook, iki araca da `ekip` adlı yerel MCP sunucusu eklenir. Değişen dosyaların yedeği aynı klasördeki `backups` altında durur. Beyin modeli seçilirse aracın genel varsayılanı değişir; mod kapanınca eski değer geri gelir. İş kaydı `jobs.jsonl` dosyasındadır; iş tarifi ve kod içermez.

Bağlantıyı tamamen kaldırmak için önce modu kapatın, sonra çalıştırın:

```sh
/usr/bin/python3 "$HOME/Library/Application Support/AI Usage Monitor/ekip.py" uninstall
```

## Yerel model

**Yerel** sekmesi bu Mac'teki Qwen4'ü başlatır, durdurur ve ayarlar: hafıza (bağlam), cevap sınırı, düşünme, sıcaklık, hızlandırma (MTP) ve boşta kapanma. Ayarlar kaydedilir; model açıksa yeniden başlatınca geçerli olur. **Kullanım** sekmesindeki Qwen4 bölümü bugün ve toplam okunan ve yazılan token sayısını gösterir.

- Modeli LocalLLM projesindeki `servis/qwen4.mjs` çalıştırır. Kurulu kopyası, ayarları ve sayaçları `~/.localllm/qwen4/` içindedir. AI Usage Monitor kapansa da model açık kalır; boşta kalma süresi dolunca veya Mac'in belleği 10 saniyeden uzun kritik düzeyde kalınca kapanır.
- Yerel sohbet uygulamasıyla aynı kapıyı (4141) kullanır, ikisi aynı anda açılmaz. O uygulamada kullanılan token'lar da kendi günlüğünden sayılır; bunun için AI Usage Monitor'ün açık olması gerekir.
- **Claude ve Codex kullansın** açılınca iki araca da `yerel` aracı eklenir (`ekip` MCP sunucusu). Özet, çeviri ve dosyadan bilgi çıkarma gibi işleri Qwen4 yapar, dosyanın kendisi büyük modelin bağlamına girmez. Yalnız verilen klasördeki, gizli olmayan metin dosyalarını okur. Model kapalıysa araç onu başlatmaz. Ekip modundan bağımsızdır.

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
/usr/bin/python3 Tests/ekip_tests.py
```

Geçmiş testleri bellekte ayrı bir SQLite veritabanı, köprü testleri geçici klasörler kullanır.
