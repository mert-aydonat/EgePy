# EgePy Kullanım Kılavuzu

*English: [USER_GUIDE.md](USER_GUIDE.md)*

Ayrıca bak: [yol haritası ve bilinen sorunlar](ROADMAP.tr.md) · [değişiklik günlüğü](../CHANGELOG.tr.md) ·
[geliştirme günlüğü](DEVELOPMENT_LOG.tr.md)

EgePy, Python öğrenmek için yapılmış bir macOS editörüdür: kodu yazarsın, çalıştırırsın,
adım adım izlersin ve hatalarını sade bir dille anlatılmış görürsün. İçinde kendi Python'u
(3.13) vardır; ayrıca bir şey kurmana gerek yoktur.

> **Mac'te F tuşları:** F5, F6, F7, F8 gibi kısayollar için çoğu Mac'te **Fn** tuşuna da basman
> gerekir (Fn+F5). Bunu kapatmak için: **Sistem Ayarları → Klavye → Klavye Kısayolları… →
> İşlev Tuşları → "F1, F2 vb. tuşları standart işlev tuşları olarak kullan"** seçeneğini aç.
> Her F tuşu kısayolunun bir de Fn'siz karşılığı vardır (ör. F5 yerine ⌘R).

## Başlamadan önce: EgePy'yi ilk kez açmak

EgePy bir Apple Developer ID ile imzalanmadığı için indirdiğin kopyayı ilk kez açtığında macOS
onu durdurur ("Apple … doğrulayamadı" uyarısı). Bunu yalnızca bir kez yaparsın:

- **macOS 15 (Sequoia) ve sonrası:**
  1. EgePy'ye çift tıkla. Uyarı penceresinde **Bitti**'ye tıkla, **Çöp Sepetine Taşı**'ya *değil*.
     (Bitti uygulamayı açmadan pencereyi kapatır; bu beklenen davranıştır.)
  2. Hemen ardından **Sistem Ayarları → Gizlilik ve Güvenlik**'i aç, en alta ("Güvenlik"
     bölümü) kaydır ve EgePy ile ilgili mesajın yanındaki **Yine de Aç**'a tıkla.
  3. Mac parolanı gir ve yeniden **Yine de Aç**'a tıkla. EgePy açılır; sonraki açılışlar
     normaldir.

  Not: **Yine de Aç** düğmesi denemeden sonra yaklaşık bir saat görünür kalır;
  göremiyorsan 1. adımı tekrarla.
- **macOS 14 (Sonoma):** Finder'da `EgePy.app`'e Control tuşuyla tıkla (ya da sağ tıkla),
  **Aç**'ı seç, açılan pencerede yine **Aç**'a tıkla.
- **Ya da Terminal'de:**

  ```bash
  xattr -dr com.apple.quarantine /Applications/EgePy.app
  ```

  İpucu: `xattr -dr com.apple.quarantine ` yaz (sonunda bir boşlukla), sonra `EgePy.app`'i
  Finder'dan Terminal penceresine sürükle; yolu kendiliğinden yazılır. Return'e bas.

## 1. Çalıştırma: Run / Stop

- **Run** (▶, **⌘R** ya da F5): dosyayı kaydeder ve çalıştırır. Çıktı alttaki **Shell**'de görünür.
- **Stop** (■, **⌘.** ya da ⌃F2): çalışan programı durdurur. Program çalışmıyorken Python'u
  yeniden başlatır ("Backend restarted.").
- **⌃C** (Shell'deyken): programa `KeyboardInterrupt` gönderir — tıpkı Terminal'deki gibi.
- Kaydedilmemiş (adsız) bir sekme de çalıştırılabilir.
- Program sıfırdan farklı bir kodla biterse (ör. `sys.exit(3)`) Shell'de soluk bir
  "Exit code 3" notu görünür; bu not kopyalanan çıktıya ve testlere girmez.

## 2. Shell

Shell hem programın çıktısının hem de Python'un etkileşimli istemi (`>>>`) olduğu yerdir.

- Program bittikten sonra programın değişkenleri Shell'de kullanılabilir (`>>> isim.upper()`).
- `input()` istediğinde Shell'e yazıp Return'e basarsın.
- **↑ / ↓**: önceki komutlar · **⌃D**: girişin sonu (EOF) · **⌘K**: Shell'i temizle ·
  **⌥⌘C**: tüm çıktıyı kopyala.
- Traceback'teki `File "...", line N` satırlarına tıklayınca editör o satıra gider.
- Çok uzun çıktılarda Shell en fazla 10.000 satır tutar (Ayarlar'dan değiştirilebilir).

## 3. Debugger

**Debug** (🐞, **⇧⌘R**) programı izleyerek çalıştırır. Breakpoint yoksa ilk satırda durur.
Duraklayınca sarı satır o an çalışacak satırdır; sağda **Call Stack** (hangi fonksiyonun içindesin),
**Variables** (değişkenler, `repr()` ile) ve **Watches** görünür. Duraklamışken editör salt
okunurdur; düzenlemek için Stop'a bas.

| İş | Kısayol |
|---|---|
| Breakpoint koy / kaldır | satır numarasının soluna tıkla ya da **⌘\\** |
| Koşullu breakpoint (ör. `i == 500`) | breakpoint'e sağ tıkla → koşul, ya da **⌥⌘\\** |
| Tüm breakpoint'leri kaldır | **⇧⌘\\** |
| Devam (Continue) / Duraklat | **⌃⌘Y** |
| Step Over — satırı çalıştır, fonksiyona girme | **F6** |
| Step Into — fonksiyonun içine gir | **F7** |
| Step Out — fonksiyondan çık | **F8** |
| Run to Cursor — imlecin olduğu satıra kadar çalıştır | **⌥⌘R** (ya da sağ tık) |
| Seçili ifadeyi Watches'a ekle | **⇧⌘E** |

- **Watches**: "Add expression…" satırına bir ifade yaz (ör. `len(liste)`, `x * 2`); her duraklamada
  yeniden hesaplanır. Değişen değerler turuncu görünür.
- Duraklamışken Shell'e yazdığın kod o anki fonksiyonun içinde çalışır (`(paused) >>>`).
- Call Stack'te bir satıra tıklayınca o fonksiyonun değişkenleri gösterilir.

## 4. Debug by Expressions

**Debug → Debug by Expressions** (**⌥⇧⌘R**) programı **ifade ifade** izler: bir satırın içindeki her
parçanın (ör. `a + b`, `len(x)`, `f(3)`) değeri sırayla, parçanın yanında görünür.

- **Step Into (F7) her basışta bir sonraki ifadeye geçer** — satır satır değil, ifade ifade.
  Önce `b`'nin değeri, sonra `a + b`, sonra çağrının sonucu… böylece bir satırın nasıl
  hesaplandığını tek tek görürsün.
- Step Over (F6) satırın kalanını tek seferde bitirir; Continue sonraki breakpoint'e gider.
- Hata olan alt ifade kırmızı bir kutuyla gösterilir.
- Öğrenme modunda menüde görünür; Pro modda gizlidir.

## 5. Test çalıştırıcı (lab testleri)

Bir ödevin "şu girdiye şu çıktıyı vermeli" kontrollerini kaydedip tek tuşla çalıştırırsın.

- **⌘U** testleri çalıştırır; test yoksa **Tests** panelini açar (**⌥⌘4** ile de açılır).
- **Add First Test / +**: bir test ekler. Her test: **girdi** (her satır bir `input()` cevabı),
  **beklenen çıktı**, isteğe bağlı **seed** (rastgele sayılar her seferinde aynı olsun diye) ve
  **süre sınırı**.
- **"Son çalıştırmayı test olarak kaydet"** (**Run → Save Last Run as Test…** ya da panelde ↓
  simgesi): az önce Run ile çalıştırdığın programın girdilerini ve çıktısını, onayından sonra
  yeni bir test yapar. En kolay yol: programı bir kez doğru çalıştır, sonra kaydet.
- Kalan bir testte beklenen (−) ve gerçek (+) çıktı satır satır karşılaştırılır.
- `input()` istemleri ("Adınız: ") varsayılan olarak karşılaştırmaya girmez (dişli simgesinden
  değiştirilebilir). Testler programın yanında `<ad>.egepy-tests.json` dosyasında durur.
- Program testin verdiğinden fazla girdi isterse ("The test gave 2 inputs, but the program asked
  for a 3rd…"), girdilerin bir kısmını hiç kullanmazsa ya da sonsuz döngüye girerse bu açıkça yazılır.
- Breakpoint koşulunu düzenlemek için satır numarasının soluna sağ tık (ya da ⌃-tık) da olur;
  editörde sağ tık menüsünde Run to Cursor ve Add to Watches vardır.

## 6. Öğrenme (Learning) / Pro mod

**⌃⌘M** ya da araç çubuğundaki 🎓/⚡ düğmesi:

- **Learning:** hata kartları (traceback'in altında sade İngilizce açıklama), üzerine gelince
  belgeler, parametre ipuçları, otomatik tamamlama (⌃Space), canlı hata kontrolü (yazarken
  altı çizilen hatalar), tanıma git (⌘-tık, F12), Debug by Expressions.
- **Pro:** hepsi kapalı — sınavdaki gibi sade; yalnızca renkli kod ve ham traceback.
- **Ayarlar → Assistance**'ta her özellik ayrı açılıp kapatılabilir ("Custom").

Hata kartı yalnızca her cümlesi programın o anki gerçek değerleriyle doğrulanabiliyorsa
gösterilir; emin olunamayan durumlarda kart çıkmaz, yalnızca Python'un kendi mesajı görünür.

## 7. Paket yöneticisi

**Tools → Manage Packages…** (**⇧⌘P**): `numpy`, `matplotlib`, `requests` gibi paketleri kurar,
günceller, kaldırır. Paketler uygulamanın dışına, kullanıcı klasörüne kurulur (EgePy'yi
güncellemek paketleri silmez). Bilinen bir paket eksikse hata kartında **Install …** düğmesi
çıkar. Paket değiştikten sonra Shell onu önceden içe aktardıysa **Stop**'a bas.

## 8. Run in Terminal

**Run → Run in Terminal** (**⌃⌘R**, araç çubuğuna "Terminal" düğmesi de eklenebilir:
araç çubuğuna sağ tık → Customize Toolbar…): dosyayı kaydeder ve macOS **Terminal**'inde yeni bir
pencerede, EgePy'nin kendi Python'u ve paketleriyle çalıştırır. Çalışan komut pencerede görünür;
**↑** ile tekrar çalıştırabilirsin.

İlk seferde macOS, "EgePy, Terminal'i denetlemek istiyor" diye sorar — **İzin Ver / OK**'a bas.
İzin vermezsen EgePy Terminal'i başka bir yolla açar (program yine çalışır ama ↑ ile tekrar
çalıştırılamaz). İzni sonradan **Sistem Ayarları → Gizlilik ve Güvenlik → Otomasyon → EgePy →
Terminal**'den değiştirebilirsin.

## 9. Tüm kısayollar

| Menü | Kısayol | İş |
|---|---|---|
| File | ⌘T / ⌘N | yeni sekme / yeni dosya |
| | ⌘O / ⇧⌘O | aç / klasör aç |
| | ⌘S / ⇧⌘S / ⌥⌘S | kaydet / farklı kaydet / tümünü kaydet |
| | ⌘W / ⇧⌘W | sekmeyi / pencereyi kapat |
| | ⌃Tab / ⌃⇧Tab | sonraki / önceki sekme |
| Edit | ⌘Z / ⇧⌘Z, ⌘X ⌘C ⌘V ⌘A | geri al / yinele, kes kopyala yapıştır tümünü seç |
| Editör | ⌃Space | otomatik tamamlama |
| | ⌘-tık / F12 | tanıma git |
| View | ⌘+ / ⌘- / ⌘0 | yazıyı büyüt / küçült / normal |
| | ⌘1 / ⌘2 | editöre / Shell'e geç |
| | ⌘K / ⌥⌘C | Shell'i temizle / tüm çıktıyı kopyala |
| | ⌃⌘S | dosya listesini gizle/göster |
| | ⌥⌘E / ⇧⌘Y | editörü / Shell'i gizle-göster |
| | ⌥⌘0 / ⌥⌘1 / ⌥⌘2 / ⌥⌘3 / ⌥⌘4 | sağ panel / Call Stack / Variables / Watches / Tests |
| | ⌃⌘M | Learning ↔ Pro |
| Run | ⌘R (F5) | çalıştır |
| | ⌘. (⌃F2) | durdur / Python'u yeniden başlat |
| | ⌃C | KeyboardInterrupt |
| | ⌃⌘R | Run in Terminal |
| | ⌘U | testleri çalıştır |
| Debug | ⇧⌘R / ⌥⇧⌘R | Debug / Debug by Expressions |
| | ⌃⌘Y | devam / duraklat |
| | F6 / F7 / F8 | Step Over / Step Into / Step Out |
| | ⌥⌘R | Run to Cursor |
| | ⌘\\ / ⌥⌘\\ / ⇧⌘\\ | breakpoint / koşul / hepsini kaldır |
| | ⇧⌘E | Watches'a ekle |
| Tools | ⇧⌘P | paket yöneticisi |
| EgePy | ⌘, | ayarlar |
| Shell | ↑ ↓ · ⌃D · ⌃C | geçmiş · EOF · KeyboardInterrupt |

## 10. Bir şey tuhaf görünürse ne yapmalı?

1. **Run in Terminal (⌃⌘R) ile karşılaştır.** Aynı Python, aynı paketler, ama EgePy'nin araya
   girmediği gerçek bir Terminal. Çıktı, hata ya da davranış **farklıysa hata EgePy'dedir** —
   EgePy'nin her yolu (Run, Debug, Debug by Expressions, testler) saf Python ile birebir aynı
   davranmak üzere test edilir. Programı, ne beklediğini ve ne gördüğünü not edip bildir.
2. Terminal'de de aynıysa davranış Python'un kendisidir (ör. `"Iğdır".lower()` Python'da
   `"iğdır"` verir, Türkçe kurallarla `"ığdır"` değil).
3. Shell tuhaf durumdaysa **Stop**'a bas — Python temiz bir şekilde yeniden başlar.
4. Bir hata kartı yanlış ya da kafa karıştırıcı görünürse Pro moda geç (⌃⌘M) ve ham traceback'e
   bak; kartı bildir. Yanlış kart, hiç kart olmamasından kötüdür.
5. Uygulamayı sıfırlamak için: [README.tr.md](../README.tr.md) içindeki "Dosyalar nerede, nasıl sıfırlanır" bölümü.
