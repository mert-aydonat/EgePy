# EgePy Geliştirme Günlüğü

*English: [DEVELOPMENT_LOG.md](DEVELOPMENT_LOG.md)*

Güncel yol haritası ve bilinen sorunlar: [ROADMAP.tr.md](ROADMAP.tr.md) · Sürümlere göre değişiklikler: [CHANGELOG.tr.md](../CHANGELOG.tr.md)

İşaretler: `[ ]` yapılmadı · `[x]` yapıldı ve test edildi · `[~]` kısmen / not var

## Her aşamanın bitiş ölçütü
Her aşama sonunda, aşama sınırında durulur (yarım aşama bırakılmaz):

- [ ] Derleme (`scripts/build.sh`) temiz
- [ ] Tüm testler yeşil: **`scripts/test_all.sh`** (bütün test paketleri + self-test Learning ve Pro/koyu modda). İçinde fark testi korpusu (`Tests/corpus`, saf python3 ile EgePy'nin her yolu, tek karakter fark = hata), Variables ↔ `repr()` testi ve "yanlış açıklama yok" testi de var
- [ ] Aşamaya özel yeni testler eklendi
- [ ] Performans yeniden ölçüldü: `Tests/bench_debugger.py` (Run/Debug), print seli (selftest)
- [ ] Bu dosya güncellendi
- [ ] Git commit
- [ ] **Yedek (kalıcı kural):** `scripts/backup.sh stage-N` — HEAD'e `stage-N` etiketi verir, tüm geçmişi
      `git bundle create --all` ile `~/Documents/EgePy-Yedek/EgePy-<tarih>-stage-N.bundle` olarak kaydeder,
      paketi geçici klasöre `git clone` ile geri yükleyerek doğrular, en son 5 yedeği tutar
- [ ] DUR: geliştirici dener ve onaylar

Kaynak kod GitHub'da: [github.com/mert-aydonat/EgePy](https://github.com/mert-aydonat/EgePy). `scripts/backup.sh` ile alınan yerel bundle yedekleri (`~/Documents/EgePy-Yedek`, iCloud'da) ek güvence olarak sürüyor (çalışma klasörü iCloud'da değildir).

## Tamamlananlar (önceki oturumlar)
- [x] Run/Stop, `input()` destekli Shell, sıralı stdout/stderr, paketlenmiş çıktı, aç/kaydet, karanlık mod
- [x] Shell ayarları, satır sınırı, kopyalama
- [x] `sys.monitoring` debugger: breakpoint, adımlar, Call Stack, tembel Variables, post-mortem
- [x] Yerel NSSplitView arayüz, araç çubuğu, durum çubuğu
- [x] Paket yöneticisi (pip), numpy/matplotlib
- [x] İsim: EgePy, yeni ikon

---

## AŞAMA 0 – Projeyi iCloud'dan çıkar
- [x] Projeyi senkronize olmayan `~/Developer/EgePy` klasörüne KOPYALA (2.023 dosya, SHA1 ile birebir doğrulandı)
- [x] Yeni konumda derleme, testler ve git geçmişi sağlam (`git fsck --full --strict` temiz, HEAD aynı)
- [x] Eski kopyayı silmeden önce geliştiriciye sor — onaylandı, `~/Documents/PyEditor` silindi (son commit'i yeni geçmişte doğrulandı)
- [x] `.DS_Store` `.gitignore`'da ve repoda değil (zaten izlenmiyordu; `Tests/repo_health.sh` bunu sürekli denetler)
- [x] GitHub yerine yedekleme: `scripts/backup.sh` (etiket + `git bundle --all` → `~/Documents/EgePy-Yedek`, son 5 yedek)
- [x] Bundle'dan geri yükleme test edildi (script her yedekte geçici klasöre `git clone` + `git fsck` yapar; `Tests/backup_test.sh`)
- [x] Geri yükleme talimatı README'de

## AŞAMA 1 – Kod zekâsı
- [x] jedi ile otomatik tamamlama (jedi 0.20.1, gömülü; dokümanlar seçilince tembel yüklenir)
- [x] Hover'da docstring / imza
- [x] Parametre ipucu (signature help; etkin parametre vurgulu)
- [~] Tanıma git (⌘-tık / F12): aynı dosyada atlar; başka dosyalar (stdlib, numpy) salt okunur önizlemede (peek) açılır — sekmeler Aşama 3'te
- [x] jedi kullanıcı kodundan AYRI süreçte (`egepy_lsp.py`); program çalışırken ve debug'da duraklamışken de çalışır (selftest doğrular)
- [x] EgePy site-packages'taki paketler (numpy vb.) tamamlanır; paket kurulunca/kaldırılınca dil süreci yenilenir
- [x] Canlı hata kontrolü (gömülü pyflakes 4.1.0): sözdizimi hatası, tanımsız isim (kırmızı), kullanılmayan import/değişken (soluk + uyarı)
- [x] Yazmayı asla bloklamaz: lint 350 ms debounce, eski istekler sunucuda atlanır, eski lint sonucu uygulanmaz
- [x] Tamamlama tipik olarak < 100 ms — ölçüldü: sunucu p50 8,7 ms / p95 23,7 ms (numpy dahil); uygulama köprüsü uçtan uca p50 13,6 ms / p95 19,6 ms; açılıştan ~4 sn sonra ilk numpy tamamlaması 27 ms (ısınma)

## AŞAMA 2 – Hata açıklama paneli
- [x] Yakalanmamış hatada traceback'in hemen altında Shell'de kart: sade İNGİLİZCE "What happened / Why / How to fix"
- [x] Kural tabanlı, çevrimdışı (`Resources/Backend/egepy_explain.py`)
- [x] O anki gerçek değerleri kullanır (örn. "The list `scores` has 5 items (valid indexes 0–4), but you used index 5 (`i` is 5)"); hatalı alt ifade PEP 657 konumlarıyla bulunur; kullanıcı kodu (property, `__getitem__`, `__repr__`) asla çağrılmaz — testle doğrulandı
- [x] Kapsam: NameError, TypeError, ValueError, IndexError, KeyError, AttributeError, ZeroDivisionError, SyntaxError, IndentationError, UnboundLocalError, RecursionError, FileNotFoundError, ModuleNotFoundError (kartta "Install …" düğmesi Manage Packages'ı paket adıyla açar) + diğerleri için genel açıklama
- [x] Traceback satırına / "Go to line"a tıklayınca editör o satıra gider ve vurgular; debug post-mortem'de ilgili Call Stack frame'i de seçilir (şimdilik çalışan dosyanın satırları; diğer dosyalar Aşama 3 sekmeleriyle)

## AŞAMA 3 – Birden fazla dosya
- [x] Sekmeler: her sekme ayrı Monaco modeli (geri alma, imleç, breakpoint ayrı); kaydedilmemiş nokta, kapatırken soru; ⌘T yeni sekme, ⌘W sekmeyi kapat, ⌃Tab / ⌃⇧Tab geçiş (her odakta çalışır); oturum (açık sekmeler) hatırlanır
- [x] Solda gizlenebilir dosya gezgini (File → Open Folder… ⇧⌘O, ⌃⌘S göster/gizle); diskteki değişiklikleri izler (FSEvents); New Python File…, Reveal in Finder
- [x] Son açılan dosyalar ve klasörler (File → Open Recent)
- [x] Çalışan dosyanın klasörü cwd ve `sys.path`'te; aynı klasördeki modüller import edilebilir; Run, aynı klasör ağacındaki kaydedilmemiş .py dosyalarını önce kaydeder
- [x] Debugger bu modüllerde (alt paketler dahil) de durur, içlerine adım atar; durunca o dosyanın sekmesi açılır; traceback bağlantıları ve tanıma git de dosyaları sekmede açar (kütüphane dosyaları salt okunur); modüldeki 3M döngüde Run 0,048 s / Debug 0,047 s
- [x] Kaydedilmemiş değişiklikler 3 sn'de bir yedeklenir (`~/Library/Application Support/EgePy/Backups`); çökme sonrası açılışta geri yükleme önerilir — `Tests/crash_restore_test.sh` uygulamayı SIGKILL ile öldürüp doğrular

- [x] (Ek istek) New / Open / Save araç çubuğunda varsayılan olarak görünür

## AŞAMA 4 – Gelişmiş debugger
- [x] Watch ifadeleri: Watches paneli (yerinde düzenleme, Delete, sağ tık menüsü, editörden "Add to Watches"); duraklamışken seçili frame'de, program bitince global'lerde değerlendirilir; hatalar değer olarak gösterilir; değerler açılabilir; liste hatırlanır
- [x] Koşullu breakpoint (örn. `i == 500`): kenar boşluğuna sağ tık / ⌥⌘\\; "=" işaretli; duraklamışken değiştirilebilir; koşul hatası programı durdurup nedenini yazar; dosya başına hatırlanır
- [x] İmlece kadar çalıştır (Run to Cursor, ⌥⌘R / sağ tık): tek seferlik; boş satır sonraki kod satırına kayar; debug yokken giriş durağı olmadan başlatır
- [x] Duraklamışken Shell (`(paused) >>>`) seçili frame'de çalışır; atamalar gerçek değişkeni değiştirir (PEP 667), değişenler vurgulanır; ⌃C ve `exit()` oturumu bozmaz
- [x] `sys.monitoring` hız avantajı korundu; koşullu breakpoint'li benchmark: 10⁶ döngü EgePy 0,37 s vs bdb/pdb (`settrace`) 1,02 s (Run 0,015 s)
- [x] İfade ifade adım atma (tasarım sunuldu, geliştirici şartlarla onayladı) — Debug by Expressions (⌥⇧⌘R):
  - [x] Anlam birebir korunur: and/or kısa devre, `a if c else b`, zincirli karşılaştırma, `+=`, atama hedefleri, walrus, comprehension, lambda, f-string, generator/yield/async, try/except/with/match/sınıf/super/dekoratör — `Tests/expr_test.py` her biri için Run çıktısı = devam eden çıktı = HER ifadede F7 ile adım adım çıktı (traceback ve hata açıklaması dahil)
  - [x] Özyineleme sınırı değişmez: fact(900) çalışır, ulaşılabilen en büyük derinlik normal Run ile aynı (994); 900 seviye derinde durup adım atılabilir
  - [x] Hatayı fırlatan alt ifade kırmızı çerçeveli (normal Debug'da da); traceback'te yardımcı fonksiyon görünmez, açıklama paneli aynı
  - [x] F7 kendi fonksiyonlarına (ve kendi modüllerine) girer, kütüphanelere girmez
  - [x] Değer etiketleri güvenli repr: boyut ve süre sınırlı (0,5 sn); hata veren/takılan `__repr__` çökertmez
  - [x] `int(input())` ortasında giriş, Stop ve ⌃C sorunsuz (ve ⌃C traceback'i normal modla aynı)

## AŞAMA 5 – Lab test çalıştırıcı
- [x] Dosya için test senaryoları: girdi (her satır bir `input()` cevabı) + beklenen çıktı; ad, isteğe bağlı zaman sınırı ve random seed
- [x] Hepsini tek tuşla çalıştır (araç çubuğunda Run'ın yanında "Run Tests", ⌘U — editör odaktayken de); ✓/✗/⚠/⏱ listesi, her testin yanında tek başına çalıştırma
- [x] Kalanlarda beklenen/gerçek satır satır fark görünümü (sondaki boşluklar "·" ile görünür); hata veren testte traceback
- [x] Her teste zaman aşımı (varsayılan 5 s); program ve başlattığı alt süreçler süreç grubuyla öldürülür
- [x] Sondaki boşlukları yok sayma seçeneği (varsayılan açık)
- [x] Senaryolar dosyanın yanında: `lab.py` → `lab.egepy-tests.json` (okunabilir JSON)
- [x] (Ek) Gizlenip açılabilen Tests paneli (Shell'in yanında, ⌥⌘4); testi olmayan dosyada ⌘U paneli açıp ilk testi eklemeye yönlendirir
- [x] (Ek) "Save Last Run as Test…": normal Run'da Shell'e yazılan girdiler ve çıktı, önce gösterilip onay alınarak teste dönüşür
- [x] (Ek) `input()` istem metinlerini çıktıdan hariç tutma seçeneği (varsayılan açık); backend `input_request` ile istem metnini de gönderir
- [x] (Ek) Testler varsayılan olarak sırayla çalışır; paralel (en fazla 4) bir seçenek
- [x] (Ek) Girdi yetmezse açık mesaj ("The test gave 2 inputs, but the program asked for a 3rd one"); girdi bitene kadar okuyan programlar yine çalışır; kullanılmayan girdi satırları için uyarı
- [x] (Ek) Test başına random seed (`random.seed(değer)` program başlamadan)
- [x] Öğrenme/Pro mod: Aşama 6'da bağlandı — test çalıştırıcı iki modda da çalışır (Pro'da açıklayıcı mesajlar gizli, yalnızca durum + traceback)

## AŞAMA 6 – Learning / Pro mod
- [x] Geçiş: araç çubuğunda mod butonu (🎓 Learning / ⚡ Pro) + ⌃⌘M (hiçbir kısayolla ve Monaco ile çakışmaz; editör odaktayken de çalışır), View menüsünde "Switch to … Mode"; seçim kapanıp açılınca hatırlanır
- [x] Durum çubuğunda gösterge: Learning / Pro / Custom (tıklayınca mod değişir)
- [x] Learning: hata açıklama kartı, hover dokümanı, parametre ipucu, otomatik tamamlama, canlı hata kontrolü, tanıma git açık; Debug by Expressions menüde
- [x] Pro (sınav gibi sade): hepsi kapalı; ⌃Space (ve ⌘I, ⌥Esc) hiçbir şey açmaz; dil sürecine istek gitmez; yalnızca sözdizimi renklendirme ve ham traceback; normal Debug'daki kırmızı alt ifade çerçevesi de kapalı; test panelinde yalnızca durum + traceback; Debug by Expressions menüde gizli (kısayolu da çalışmaz)
- [x] İki modda da: Run, normal debugger (breakpoint, step, Call Stack, Variables, Watches), Shell, test çalıştırıcı, paket yöneticisi — tüm self-test Pro modda başlatılarak da geçti (`-assistMode pro`)
- [x] Ayarlar → Assistance: her özellik ayrı anahtar; mod bunların ön ayarı; tek bir anahtar değişince gösterge "Custom"
- [x] Yeni ayar: "Auto-close brackets and quotes" (Monaco autoClosingBrackets/Quotes), varsayılan kapalı, modlardan bağımsız (gerçek tuşlamayla tarayıcıda da doğrulandı)
- [x] Debug by Expressions çalışırken mod değişirse oturum bozulmaz; menü değişikliği oturum bitince uygulanır
- [x] Geçiş anında: uygulama, backend ya da dil süreci yeniden başlatılmaz (self-test backend PID'ini kontrol eder)

---

## Aşama 6 sonrası – Python'a sadakat (test kampı)
- [x] Hata (geliştirici): Debug by Expressions'ta `print(..., end="")` alt satıra basıyordu. Sebep (b): Shell her duraklamada `(paused) >>>` istemi için yarım satırı kapatıyordu (normal debugger'da da). AST yeniden yazımı (a) suçsuzdu: backend çıktısı her modda baytı baytına aynıydı. Düzeltme: istem için eklenen satır sonu "geçici", istemle birlikte silinir; duraklamışken gelen çıktı yarım satıra eklenir
- [x] `Tests/output_test.py` + uygulama içi Shell matrisi: end/sep/flush/`sys.stdout.write`/stderr/`input()` istemleri/thread'ler — 6 çalıştırma biçiminde Shell'de görünen metin Run ile aynı; her kaydedilmiş Run bir lab testi olarak geçer
- [x] Thread'ler: adım atma takip edilen thread'de kalır; başka thread'deki breakpoint'te durulur (Call Stack thread adını gösterir); aynı anda tek thread durur. "Packages changed" notu `input()` satırını artık dondurmaz
- [x] **Fark testi** (`Tests/fidelity_test.py`, `Tests/corpus` — 146 ders programı): saf python3 ile Run, Debug, Step Over, Step Into, Debug by Expressions (devam / her adım), test çalıştırıcı karşılaştırılır (stdout, stderr, çıkış kodu). Bulunan ve düzeltilen farklar: SyntaxError'da debugger frame'i; özyineleme bütçesi (EgePy frame'leri programın derinliğinden yiyordu; `getrecursionlimit` artık 1000, `setrecursionlimit` aynı düzeltmeyle; adım adım ilerlerken debugger'ın payı ayrı ve programın sınırını Python gibi uygular); `sys.exit(3)` stderr'e yazıyordu (artık yazmaz, Shell'de kopyalanmayan soluk "Exit code 3" notu); `input()` sarmalayıcısının traceback'te görünmesi; test çalıştırıcının kendi EOF mesajı. Sonuç: 146 × 7 yol, 131.183 durak, **0 fark**
- [x] **Variables / değer etiketleri** (`Tests/values_test.py`): gösterilen değer = `repr()` (300 karakterden uzunsa tam başlangıcı + "…"). Bulunan: `reprlib` dict/set anahtarlarını **sıralıyordu** (yanlış sıra) ve kısa değerleri "..." ile kesiyordu. 38.993 değer, 0 fark
- [x] **Hata açıklamaları** (`Tests/explain_cases.py`, 66 tuzaklı vaka): her kural iddiasını önce doğrular, emin değilse kart yok (genel "henüz açıklanmadı" kartı kaldırıldı). Düzeltilen yanlışlar: set.remove/dict.pop/os.environ'u "sözlükte anahtar yok" sanmak, `del` sonrası UnboundLocal, iç fonksiyonun serbest değişkeni, düz fonksiyona "method/self" ipucu, liste–sayı karşılaştırmasında "metin" açıklaması, None'a "rakam say" ipucu, `0.0 ** -1`, elle `raise`, karşılıklı özyineleme, `os.chdir` sonrası klasör, yazım hatalı paket adına "Install" düğmesi (artık yalnızca bilinen paketler, "Did you mean numpy?")
- [x] Geliştiricinin üç onay kontrolü, korpusa eklendi (147–155): yalnızca EgePy frame'leri silinir (stdlib/site-packages kalır); `getrecursionlimit()` 1000, RecursionError traceback'i ("[Previous line repeated N more times]" dahil) Run/Debug/Debug by Expressions'ta saf Python'la aynı; `sys.exit("mesaj")` stderr + kod 1, "Exit code" notu yalnızca sıfırdan farklı kodda ve kopyalamaya/test karşılaştırmasına girmez. Ek bulunanlar: EgePy'nin önceden yüklediği 81 modül kullanıcının `random.py`'sini gölgeliyordu (artık klasördeki adlar unutulur); `print` Python katmanında olduğu için RecursionError traceback'ine `threading.py` frame'leri giriyordu (stdout artık C düzeyinde, sıra korunarak); `sys.path[0]` gerçek yol; Python 3.13'ün "consider renaming 'random.py'" mesajı (başlatma artık `python3 main.py` ile aynı)
- [x] Her aşamada otomatik: `scripts/test_all.sh`

## Açıklama kartı kalite seferberliği (geliştirici: "Kart ancak %100 doğruysa gösterilir")
- [x] **Aşama A – teşhis:** 65 eski tuzaklı vakada 32 yanlış kart, 7 kök neden (kullanıcının kendi `raise`'i, gevşek eşleşme, kütüphane içi hata, doğrulanmamış çıkarım, sabit metin, genel "her şeye kart", çökme)
- [x] **Aşama B – kurallar yeniden yazıldı** (`egepy_explain.py`): her kural yapısal veriye dayanır — hatayı atan komut (`tb_lasti` → `dis`), konum (`co_positions` → tek AST düğümü), gerçek değerler (kullanıcı kodu çalıştırmadan okunanlar). Önkoşul doğrulanamazsa kart yok. Kendi "did you mean" tahminimiz yok, Python'un önerisiyle hiç çelişmez; kullanıcının kendi `raise`'ine ve yakalanıp yeniden atılan hataya kart yok; kütüphane hataları yalnızca dosya adıyla
- [x] **Aşama C – test setleri** (`Tests/explain_tricky.py` 356 tuzaklı vaka — ilk 65 dahil, `Tests/explain_normal.py` 114 normal öğrenci hatası; her biri beklenen sonuç + gerçek değerlerle; çalıştırıcı `Tests/explain_suite.py`, `test_all.sh` içinde)
- [x] **Aşama D – bağımsız denetim:** her turda yeni denetçiler yalnızca programı, traceback'i ve kartı gördü

| Tur | Kart | Doğru | Yanıltıcı | Gereksiz | Yapılan |
|---|---|---|---|---|---|
| 1 | 351 | 291 | 48 | 12 | NameError yalnızca doğrulanmış sebeple; sabit `0`/`[]` için "kodu değiştir"; `int()` metni ve taban ipuçları; UnboundLocal "neden"i duruma göre (global / dış fonksiyon `nonlocal` / çalışmayan atama); for döngüsünde açma; dosya kartları (klasör yok / tam yol / klasör fonksiyonları); KeyError tür uyuşmazlığı ve `+=` ile sayma; AttributeError'da `dir()` ve "None'ın metodu yok" kalktı; anlamsız dönüşüm önerileri kalktı; modüldeki SyntaxError dosyayı adlandırır |
| 2 | 319 | 303 | 4 | 12 | genel "X türünün Y özelliği yok" kartı kalktı (yalnızca noktayla yazılmış sözlük anahtarı); `2(x+1)`; `None < 1`; koddaki sabit metinle `int()`; `if x = 3:` örneği öğrencinin kendi satırıyla |
| 3 | 304 | 302 | 2 | 0 | yakalanıp yeniden atılan hata → kart yok; `total += 'five'` için geçersiz `str(total) +=` önerisi kalktı |
| 4 | 305 | 304 | 1 | 0 | var olmayan klasördeki dosyayı okumada "klasörü oluştur" önerisi kalktı |
| son kontrol | 18 (değişen + tüm dosya kartları) | 18 | 0 | 0 | — |

- [x] **Sonuç:** son sürümdeki her kart bağımsız denetçiye göre doğru; testlere göre 470 vakada 0 hata (305 kartlı, 165 kartsız). Normal sette kapsama: **114 programın 94'ünde kart (%82)** — kartsız kalan 20: doğrulanmış ek sebebi olmayan NameError'lar (9; 8'inde Python'un kendi "Did you mean" / "Did you forget to import" önerisi var), mesajın her şeyi söylediği AttributeError'lar (5; 2'si Python önerili) ve TypeError'lar (5), değeri kod çalıştırmadan sayılamayan bir açma hatası (`a, b = input().split()`)
- [x] Kaldırılan / kısıtlanan kurallar `egepy_explain.py` sonunda listeli
- [x] Fark testi yeniden: 155 program × 7 yol, 170.458 durak, 0 fark; 41.008 değer = `repr()`

## Shell print seli benchmark'ı (geliştiricinin isteği)
- [x] `scripts/bench_flood.sh [tekrar=20] [sınır=1.0]`: gerçek uygulamada REPL 300 bin satır basar, N kez arka arkaya; her tur Return'den istemin geri gelip Shell'in çizilmesine kadar ölçülür (Shell temizlenmez: 2. turdan itibaren satır sınırı her partide kırpar). Uygulama içi kontroller: tüm çıktı + istem görünür, Shell ~maxLines satır tutar. Yavaş bir turda olay özeti rapora yazılır; `EGEPY_FLOOD_SAMPLE_DIR` ile takılan turda backend ve uygulamanın `sample` yığınları + backend thread'lerinin Python yığınları (faulthandler) alınır
- [x] **Bulunan hata (kilitlenme):** ilk 20'lik ölçüm temizdi, ama `test_all` içinde 14. turda ve 400'lük denemede 95. turda sel takıldı (çıktı yarıda, istem yok, backend tamamen sessiz) — 18 Kasım gecesinin tek seferlik "20,02 sn"si de buydu. Yığınlar: ana thread `Channel.send()` içinde kanal kilidini tutarken stdout tamponunu iç boruya yazıyordu, boru doluydu; boruyu boşaltan tek thread (fd-pump) aynı kilidi bekliyordu; flusher tampon kilidini bekliyordu. C düzeyinde stdout değişikliğiyle gelmişti. **Düzeltme:** stdout tamponu kilit alınmadan önce boşaltılır, kilit altında yalnızca borudan bloklamadan okunur (sıra aynen korunur — fark testi ve çıktı-modu testleri yeşil)
- [x] Kalıcı testler: `Tests/flood_test.py` (uygulama olmadan, olayları uygulamanın hızında — kare başına 160 KB — okuyarak 100 sel; eski kod 35–37. turda takılıyor, yeni kod 300 turda takılmadı) ve `test_all.sh` içinde `shell_flood`: gerçek uygulamada 20 tur, **her tur ≤ 1 sn** (eşik 0,1 sn ile denendi: test kalıyor). Normal self-test'in sel ölçümüne de 1 sn kontrolü eklendi
- [x] Ölçüm, düzeltmeden sonra (20 tur, varsayılan 10k satır): en hızlı 0,218 / medyan 0,231 / en yavaş 0,235 sn; 400 tur arka arkaya: 0,217 / 0,229 / 0,248 sn. Düzeltmeden önce takılmayan turlar da aynıydı (Pro ayarları 0,219 / 0,221 / 0,236; uygulama gizliyken 0,219 / 0,222 / 0,235 — App Nap etkisi yok)
- [x] Süreyi belirleyen: olaylar Shell'e 60 Hz'lik bir zamanlayıcıyla, kare başına 160 KB bütçeyle aktarılır; 300k satır ≈ 2 MB ≈ 13 kare ≈ 0,22 sn (backend tek başına 0,06 sn)

## Kilitlenme taraması, sel stres testleri, Thread Sanitizer (geliştiricinin isteği)
- [x] Yedek: `stage-6-deadlock` etiketi + bundle
- [x] **Tarama** — kilit (ya da ana thread) tutulurken bloklayan okuma/yazma yapan her yer:

| # | Yer | Bulgu | Karar |
|---|---|---|---|
| P1 | backend `Channel.send/output/flush` | kanal kilidi altında stdout tamponunu boruya yazıyordu | **gerçek kilitlenme** — düzeltildi (`0c6291f`) |
| P2 | debugger `_stop` | `stop_lock` altında `sys.stdout.flush()` | döngü yok (pump `stop_lock` istemez) — stres testiyle doğrulandı (`threads`) |
| P3 | backend `Channel._write` | kanal kilidi altında olay borusuna yazar (satır bütünlüğü/sıra için) | döngü yok — geri basınç + Ctrl+C + 300 KB komut + Stop altında doğrulandı |
| P4 | dil süreci `send` | `out_lock` altında stdout'a yazar | döngü yok — cevaplar okunmazken 2 MB istekle doğrulandı (`lsp`) |
| S1 | Swift `BackendProcess.send` | komutları ana thread'de bloklayan yazmayla gönderiyordu | **düzeltildi**: seri arka plan kuyruğu; boru da o kuyrukta kapanır; Ctrl+C önceki komutları geçmez |
| S2 | Swift `LanguageService.request` | aynı kalıp | **düzeltildi**: aynı yöntem |
| S3 | Swift paket yöneticisi (`pip list`) | stderr borusunu kimse okumuyordu (64 KB'ta pip donar) | **düzeltildi**: her boru kendi işleyicisiyle EOF'a kadar okunur |
| S4 | Swift paket yöneticisi | pip bitince ana thread'de `readToEnd()` (açık kalan boruda donma) | **düzeltildi**: bekleme ana thread'i tutmaz, çıkıştan 3 sn sonra vazgeçer |
| S5 | Swift `LabTestProcess` | `truncated` iki thread'den kilitsiz yazılıyordu (veri yarışı) | **düzeltildi**: her okuyucunun kendi bayrağı |

  Sorunsuz bulunanlar: Swift olay kuyruğu/okuyucuları, test çalıştırıcının okuyucuları, test harness'ı, pip başlatıcısı, Debug by Expressions kancaları; SIGPIPE yok sayılıyor.
- [x] **stderr hızlandırması** (yalnızca risksiz kısım; doğruluk ve sadakat testleri yeşil): fd borularını boşaltmak için `select(0)` (macOS'ta `poll()` çağrı başına 6 µs, istisna fırlatan boş `read` 0,5 µs), flusher'a uyandırma işareti bir kez. "Kısa okuma = boru boş" kısayolu teorik risk yüzünden **alınmadı**. 300k satır stderr: 1,26 → 0,45 sn; stdout/stderr dönüşümlü: 1,77 → 1,53 sn
- [x] **Backend stres paketi** `Tests/flood_test.py` — 15 senaryo × 100 tur, uygulamanın okuma modeliyle (4 MB'lık kuyruk + kare başına 160 KB): stdout, slowread (borular hep dolu; eski kod 19. turda takılıyor), stderr, mixed (satır satır sıra), cwrite (`os.write`), input, interrupt (Ctrl+C), debug, debug_bp, expr, expr_bp, testrun, threads (P2), backpressure (P3: kuyruk dolup backend kanal kilidi altında beklerken 300 KB cevap + Ctrl+C), lsp (P4). Eşik 1 sn (stderr içerenler 3 sn)
- [x] **Uygulama içi senaryolar** (`scripts/bench_flood.sh`, `EGEPY_FLOOD_MODE`), 100'er tur: sel (300k satır), sel sırasında Stop, geri basınç altında 300 KB komut + Stop (kuyruğun >4 MB dolu olduğu doğrulanır), geri basınç altında `input()`, yarım protokol satırı (sahte backend yarım satır yazar, sonra Stop / çıkış: yalnızca tam satırlar gelir, hata yok); her turda Shell'de protokol parçası ya da bozuk karakter olmadığı kontrol edilir
- [x] **Yarım protokol satırı**: Swift okuyucusu EOF'ta bitmemiş satırı atıyor, ayrıştırılamayan satırı yok sayıyor (Stop'ta zaten kuyruk kapanıyor) — `halfline` senaryosu doğruluyor
- [x] Paket yöneticisinin süreç çalıştırıcısı ayrı fonksiyon (`PackageManager.execute`); self-test: stdout yakalanırken stderr'e 500 KB, boruyu açık tutan alt süreç (ana thread bu sırada çalışmaya devam eder), çevrimdışı `pip list`
- [x] **Thread Sanitizer**: `scripts/build.sh --tsan` (ayrı `EgePy-TSan.app`, kurulmaz), `scripts/test_all.sh --tsan`: iki self-test + 5 uygulama içi sel senaryosu × 100 tur; TSan raporu = kalma. Sonuç: **0 rapor**. TSan'ın tek bulgusu bir zamanlama varsayımıydı (otomatik tamamlama listesi sabit 1,2 sn beklenerek kontrol ediliyordu; artık 6 sn'ye kadar yoklanıyor)

## v1.0 son dokunuşlar
- [x] **Uyku kanıtı:** önceki tam test koşusunda takılan 4 sel senaryosu (interrupt, debug, debug_bp, expr — art arda) `pmset -g log`'daki 4 uyku dilimiyle (12:18:35 kapak 246 sn, 12:22:53 337 sn, 12:28:35 48 sn, 12:29:34 167 sn) birebir örtüşüyor: her senaryonun süresi = kalmadan önceki turların normal süresi (10/12/6/10 sn) + sıradaki uyku dilimi (256/349/53/178 sn). Mutlak zaman da tutuyor (koşu 12:11:40'ta başladı, interrupt ≈ 12:18:25'te). Uykuda süreçler duruyor, testin 1 sn'lik süresi duvar saatiyle ölçüldüğü için uyanınca o tur "gecikmiş" sayılıyor; uyumayan hiçbir tur takılmadı ve 4 senaryo tekrarda 100'er turu geçti
- [x] **Uyku/uyanma senaryosu** (`EGEPY_FLOOD_MODE=sleepsim`, `test_all.sh` içinde): uygulama + backend SIGSTOP ile 5 sn birlikte dondurulur (uykudaki gibi), sonra devam ettirilir — (a) sel ortasında: sel sonuna kadar gider, Shell temiz; (b) `input()` beklerken: cevap ("Ayşe") alınır; (c) Debug'da breakpoint'te duraklamışken: duraklamış Shell çalışır, Continue ile program biter. 5 tur, uyanıştan sonra en yavaş 0,47 sn. Gerçek uyku (kapak) için elle test talimatı raporda
- [x] Araştırılan bulgu: senaryonun ilk sürümünde debug turu 30 sn takıldı — test, duraklamanın eski "paused_prompt" olayını yeni sanıp Shell komutu sürerken Continue'ya basıyordu (o anda düğme doğru olarak "Pause" anlamında); test düzeltildi, EgePy'de hata yok

- [x] **Run in Terminal** (Run menüsü, ⌃⌘R, özelleştirilebilir araç çubuğunda "Terminal" düğmesi): kaydedilmemişse kaydeder (adsız sekme için Save As), macOS Terminal'de yeni pencerede görünür komut: `cd '<klasör>' && env -u PYTHONPATH -u PYTHONHOME PYTHONUSERBASE='<EgePy paketleri>' '<gömülü python3>' -B -X utf8 '<dosya>'`. EgePy paketleri Python'un kendi kullanıcı-site düzeneğiyle gelir. İlk seferde macOS'un Otomasyon izni için önceden açıklama; izin verilmezse `.command` dosyasıyla açılır ve nasıl izin verileceği söylenir
- [x] Testin bulduğu iki fark, düzeltildi: (1) `sys.argv[0]` (Run tam yol, Terminal kısa ad) — Terminal de tam yolu kullanır (argv, `__file__`, traceback aynı); (2) `sys.path` sırası — Run EgePy paketlerini paketlenmiş site-packages'tan **sonra** koyuyordu; Python (ve EgePy'nin pip'i) kullanıcı sitesini **önce** koyar: Run ve test çalıştırıcı artık Python gibi. Self-test: ⌃⌘R, menü, komut; komut zsh ve bash ile çalıştırılır, "Ödev Klasörü çğıİöşü/şekil ödevi.py" için argv, klasör, tüm `sys.path`, UTF-8, Türkçe girdi/çıktı Run ile aynı. Gerçek Terminal'de `.command` yolu da denendi (aynı sonuç)
- [x] **Self-test ve görünmez pencere** (araştırıldı): yeniden başlatmadan sonra 3 editör kontrolü kalıyordu; eski commit de aynı şekilde kalıyordu → kod değil ortam. Kanıt: kalan koşular `pmset`'teki ekran kapalı aralığına (17:40:50–18:02:03, ekran uykusu 10 dk) denk geliyor ve self-test penceresi `visible=false` kaydetti; ekran kapalıyken/pencere örtülüyken WebKit editörü çizmiyor. Düzeltme: self-test ekranı açık tutar (activity), penceresini öne alır, görünmüyorsa bunu açıkça söyler; `test_all.sh` `caffeinate` ile çalışır. Ek kontrol: örtülü pencerede yapılan değişiklik, pencere görününce çiziliyor (gerçek kullanımda bir şey kaybolmuyor)

- [x] **Temiz kurulum (yedekten):** son bundle (`stage-6-deadlock`) geçici klasöre klonlandı — `git bundle verify` "complete history", `fsck` temiz, HEAD etiketinde; `Vendor` sıfırdan indirildi (Monaco 0.57.0, CPython 3.13.18, araçlar), derleme 46 sn, o sürümün tüm `test_all.sh`'i 505 sn'de **ALL PASSED**
- [x] **İlk açılış** (`Tests/first_launch_test.sh`): kendi bundle id'si olan kopya (boş ayar alanı) + `EGEPY_STATE_ROOT` (boş Application Support/Caches): pencere ekrana sığıyor, tek adsız sekme, Learning, Shell varsayılanları, banner + istem, yazılan kod çalışıyor, paket listesi boş ve hatasız; editör ilk istemden 0,20 sn sonra hazır. Test sırasında PyEditor'dan eski ayar taşıması kapatıldı (yeni kullanıcıda o alan yok)
- [x] **Türkçe:** "Türkçe Ödevler ğüşiöç/öğrenci notları.py", Türkçe değişken adları, `input()`, `upper()/lower()` — Run çıktısı saf python3 ile birebir, Variables repr'leri, lab testi (geçen + Türkçe farkı gösteren kalan). Not: Python `"Iğdır".lower()` → `"iğdır"` verir (Türkçe yerel kuralları yok) — EgePy aynısını gösterir
- [x] **Büyük dosya** (5.000 satır, `scripts/app_check.sh bigfile`): açılış 0,14 sn; tuş başına (sonraki çizilen kareye kadar) medyan 17 ms, en kötü 22 ms; tamamlama 46–48 ms; canlı hata işareti 0,48 sn (0,35 sn yazma beklemesi dahil). Ölçüm testinde bulunan 4 test hatası (girinti bozan düzenleme, olmayan `message` alanı, yarım satır) düzeltildi; EgePy'de hata yok
- [x] **Uzun oturum** (`scripts/app_check.sh longsession`): 200 Run + 100 Debug. **Bulunan ve düzeltilen sızıntı:** her Debug oturumunda Variables'ın açılır üçgen düğmesi (NSButton + NSOutlineButtonCell, ~15 KB) bellekte kalıyordu. `heap` farkıyla bulundu; Variables/Watches/dosya gezgini kapatılarak/açılır öğesiz program ile kaynağı daraltıldı; çıplak bir NSOutlineView ile AppKit davranışı olarak yeniden üretildi (`reloadData` + yeni öğe nesneleri; `reloadItem` ve kaldır/ekle sızdırmıyor). Variables, Watches ve dosya gezgini artık satırları kaldırıp ekliyor: 600 Debug oturumunda uygulama 169–174 MB düz (önce 180→191). `leaks`: 19 KB, yalnızca sistem çerçevesi (App Intents XPC) döngüsü
- [ ] **Açık bulgu (araştırıldı, düzeltilmedi):** editörün WebKit süreci Debug oturumu başına ~120–140 KB büyüyor (1.500 oturumda 141→357 MB, sınırsız). JavaScript'in gördüğü durum sabit (1 model, 14 süsleme, 145 DOM düğümü); köprü çağrıları tek tek sınırlı; büyüme yalnızca "salt okunur + çalışma çizgisinin çizilmesi + ikisinin geri alınması" birleşiminde ve zamanlamaya bağlı — WebKit/Monaco iç çizim belleği. Etki: 100 oturum ≈ 14 MB, 1.000 ≈ 140 MB; EgePy'yi kapatıp açmak sıfırlar. Kaçınmak için debug sırasında salt okunurluk farklı yapılmalı — v1.0 öncesi riskli bulundu, geliştiricinin kararına bırakıldı
- [x] **Görsel kontrol:** açık/koyu × Learning/Pro self-test ekran görüntüleri (15'er) — kesik/bozuk öğe yok. Bulunan: ekran görüntüsü modunda "Call Stack açılmıyor" — sebep, benim tanı denemelerimin (Call Stack/Variables gizleme) gerçek ayarlara yazılmasıydı. Ayarlar geri yüklendi; **self-test artık kendi bundle id'li kopyayla çalışıyor** (`scripts/test_app.sh`, `app.egepy.EgePy.selftest`, her koşuda sıfırlanır): geliştiricinin ayarlarına hiç dokunmuyor (4 self-test öncesi/sonrası ayar parmak izi aynı)
- [x] **Çökme kurtarma:** kaydedilmemiş değişiklikle `kill -9` (SIGKILL), yeniden açılış, geri yükleme önerisi ve geri yükleme — `crash_restore` (test_all)

- [x] **v1.0 kapanış testleri:** ilk koşuda ekran kilitlendi (`IOConsoleLocked`); kilitli ekranda pencere görünmez sayılıyor ve WebKit editörü çizmiyor — self-test bunu açıkça bildirdi ("window is not visible"), arayüz denetimleri kaldı. Kilit açıldıktan sonra kendiliğinden yeniden koşuldu: `test_all.sh` 25/25 ve `test_all.sh --tsan` 8/8 **ALL PASSED**, 0 TSan raporu, koşu boyunca ekran açık. İlk koşuda iki zamanlama testinin (bp_input 35. turdan sonra, sleep_sim'in sel adımları) yavaşlaması kilitli ekranda tekrar denendiğinde görülmedi ve kilit açıkken yapılan koşuda da yoktu; o andaki sebebi sistem günlüğünden belirlenemedi (gizlilik filtresi)
- [x] Sürüm 1.0.0 (Info.plist), `~/Applications`'a kuruldu, `v1.0` etiketi + bundle yedeği

## v1.0 sonrası: özellik dondurma
- **v1.0'dan sonra yalnızca hata düzeltmeleri.** Yeni özellik yok; her düzeltme aynı test düzeniyle (`scripts/test_all.sh`, `--tsan`) gelir. Aşağıdaki "İleride" maddeleri ayrı bir sürüm kararıdır.

## Bilinen sorunlar (v1.0)
1. **WebKit belleği Debug oturumu başına ~130 KB büyüyor — v1.1'de düzeltilecek.** Editörün WebKit süreci her Debug oturumunda büyüyor ve sınırsız (1.500 oturumda 141→357 MB; 1.000 oturumda ≈140 MB). Uygulama ve backend sabit; EgePy'yi kapatıp açmak sıfırlar. JavaScript'in gördüğü durum sabit (1 model, 14 süsleme, 145 DOM düğümü); köprü çağrıları tek tek sınırlı; büyüme yalnızca "editör salt okunur + çalışma çizgisinin çizilmesi + ikisinin geri alınması" birleşiminde. Çözüm yönü: debug sırasında salt okunurluğu `updateOptions({readOnly})` dışında bir yolla sağlamak; doğrulama `scripts/app_check.sh webcalls` (`EGEPY_WEB_VARIANT=debugseq EGEPY_WEB_N=4000`) ve 1.500 oturumluk `longsession` ile
2. **Kilitli ekranda geçici yavaşlama.** v1.0 kapanış testlerinin ilk koşusunda ekran kilitliyken iki zamanlama testi bir süre yavaşladı (bp_input 35. turdan sonra 3+ sn, sleep_sim'in sel adımları 2,3 sn); kilitli ekranda yeniden denendiğinde ve kilit açıkken yapılan koşuda görülmedi; sistem günlüğü (gizlilik filtresi) sebebi göstermedi. **Hipotez:** App Nap / zamanlayıcı kısma (Shell'e çıktı aktaran 60 Hz zamanlayıcı yavaşlayınca geri basınçla program da yavaşlar). **Tekrarlanırsa:** program çalışırken `NSProcessInfo.beginActivity(options: .userInitiated…)` alıp aynı koşulda ölçmek — yavaşlama kalkarsa hipotez doğrulanır ve düzeltme odur

## İleride (v1.0'a dahil değil)
### (a) C/C++ desteği
- Derleyici: Apple clang (Command Line Tools'ta var) — tek dosya ve küçük çok dosyalı projeler, `-g -O0`, uyarılar açık
- Debugger: LLDB (CLT'de var), Python debugger'ıyla aynı arayüz (breakpoint, koşullu breakpoint, adım, Call Stack, Variables, Watches) — LLDB'nin Python API'si ya da `lldb-dap` üzerinden
- Kod zekâsı: clangd (tamamlama, tanıma git, canlı hata) — jedi/pyflakes'in yerini alan dil süreci
- Hata yakalama: AddressSanitizer (+ UBSan) ile derleme seçeneği; bellek hatalarında sade açıklama kartı (aynı "kart ancak doğrulanmışsa" ilkesiyle)
- Test çalıştırıcı: girdi/çıktı testleri aynen çalışır (derlenmiş programla)
### (b) Windows sürümü — bugünkü macOS varsayımları (değiştirilmedi, yalnızca liste)
**Backend (`Resources/Backend/*.py`)**
- Sinyaller: `SIGINT` işleyicisi ve ertelenmiş KeyboardInterrupt (`Channel._write`), uygulama Ctrl+C'yi `kill(-pgid, SIGINT)` ile gönderiyor (Windows'ta `CTRL_C_EVENT`/`GenerateConsoleCtrlEvent` gerekir); Debug by Expressions'ın `repr` zaman sınırı `signal.setitimer(ITIMER_REAL)` + `SIGALRM` (Windows'ta yok); tanı için `faulthandler.register(SIGUSR1)`
- Süreç grupları: `os.setpgrp()` (backend), `os.setpgid(0, 0)` (test kabuğu), `os.killpg(0, SIGKILL)`; Stop ve süre aşımı tüm grubu öldürüyor (Windows'ta Job Object)
- fd yönlendirme: fd 1/2 `os.pipe()` + `os.dup2` ile iç borulara, fd 0 `/dev/null`'a (`os.devnull`); `os.set_blocking` ve `select.select` borular üzerinde (Windows'ta `select` yalnızca soketlerde çalışır) — pump/flusher düzeni yeniden yazılmalı
- Yollar: `os.path.realpath`, `sys.base_prefix + os.sep` ile "stdlib mi" kontrolü, `"site-packages"` metin araması, kullanıcı-site yerleşimi (`posix_user` şeması: `lib/python3.13/site-packages`), büyük/küçük harf duyarlı yol karşılaştırmaları (Windows'ta `normcase` gerekir)
- Kodlama: `-X utf8` ve stdout'un UTF-8 `TextIOWrapper`'ı (Windows'ta konsol kodlaması farklı); `PYTHONIOENCODING=utf-8`
- Satır sonları: Shell ve test karşılaştırmaları `\n` varsayıyor; `TextIOWrapper`'ın `newline` ayarı Windows'ta `\r\n` üretir
- macOS'a özgü: `_disable_app_nap` (NSProcessInfo, ctypes — `sys.platform != "darwin"` korumalı)
**Editör (`Resources/Web/editor.js`, `index.html`)**
- Kısayollar: `KeyMod.WinCtrl` (Mac'te Control; Windows'ta Windows tuşu) — ⌃Space tamamlama; `KeyMod.CtrlCmd` Mac'te ⌘, Windows'ta Ctrl (çakışmalar yeniden düşünülmeli); ⌘-tık
- Yollar: `monaco.Uri.file(path)` POSIX yolları, adsız sekmeler `inmemory://egepy/<id>.py`
- Satır sonları: model metni `\n` ile Swift'e/Python'a gidiyor; CRLF dosyalarda EOL davranışı belirlenmeli
- Yazı tipi: `ui-monospace, "SF Mono", Menlo` (Windows'ta Cascadia/Consolas)
- Köprü: WKWebView `messageHandlers` ve `callAsyncJavaScript` (Windows'ta WebView2)

## Genel kurallar
- Çalışan hiçbir özellik bozulmaz; selftest her aşamada yeşil kalır.
- Performans (Run/Debug benchmark'ı, print seli) her aşamadan sonra yeniden ölçülür.
- Emin olunmayan tasarım kararlarında geliştiriciye sorulur.

## Düzeltmeler / notlar
- Aşama 3'te bulundu: Aşama 4'teki (paket yöneticisi) "matplotlib penceresi kapanınca `plt.show()` döner" testi eski bir olay yüzünden yanlışlıkla geçiyordu. Gerçek: programın kendi `plt.close()`'u sonrası macOS arka ucu bir sonraki kullanıcı olayına kadar dönmez (matplotlib/AppKit davranışı); kullanıcı pencereyi kapatınca döner (tıklama olaydır) — otomatik doğrulanamadı. Test artık `plt.show(block=False)` + `plt.pause()` ile programın devam ettiğini doğruluyor.
- Aşama 4: Debug by Expressions'ta yardımcılar adım atılmazken C fonksiyonlarıdır; F7 ile ifade adımı başlamadan önce *zaten değerlendirilmekte olan* dış ifadelerin (örn. bir fonksiyonun içindeki breakpoint'te durulduğunda çağıran satır) sonuç etiketleri gösterilmez; adım bir sonraki satırdan devam eder.
- Aşama 4: Self-test'te arka plandaki pencerede F7 tuş olayları WebKit tarafından zaman zaman geciktirildi; tuş yolu debugger senaryosunda test ediliyor, ifade senaryosu komutu doğrudan gönderiyor.
- Aşama 5: ⌘U, Monaco'nun kendi kısayolu ("cursor undo") olduğu için editör odaktayken menüye hiç ulaşmıyordu; pencere düzeyinde yakalanıyor (self-test bunu yakaladı).
- Aşama 5: Program çökerse test "error" olur (yalnızca stdout karşılaştırılır, stderr/traceback ayrıca gösterilir) — onaylanan varsayılan.
- Aşama 6: Self-test kullanıcının kayıtlı modunu okumaz/yazmaz (ayrı, geçici bir ayar deposu; varsayılan Learning, `-assistMode pro` ile Pro). Monaco'nun otomatik kapatması yalnızca gerçek tuşlamada çalıştığı için uygulama içi test ayarın Monaco'ya ulaştığını doğrular; gerçek tuşlama tarayıcıda ayrıca denendi.
- Kullanıcı programları için App Nap kapatılıyor ve program penceresine öne geçme izni veriliyor (önlem; etkisi otomatik ölçülemedi).

## Ölçüm geçmişi
| Aşama | Run (10⁷ döngü) | Debug, breakpoint yok | Print seli (300k satır) | Not |
|---|---|---|---|---|
| Başlangıç (Aşama 0 öncesi) | 0,153 s | 0,154 s | 0,35–0,39 s | önceki oturum |
| Aşama 0 | 0,158 s | 0,150 s | 0,38–0,39 s | `~/Developer/EgePy`; fark gürültü içinde |
| Aşama 1 | 0,154 s | 0,153 s | 0,39 s | + tamamlama p50 8,7 ms (sunucu) / 13,6 ms (uygulama) |
| Aşama 2 | 0,164 s | 0,152 s | 0,38 s | tamamlama 13,5 ms (uygulama); Run turu gürültülü, min 0,156 s |
| Aşama 3 | 0,164 s | 0,157 s | 0,39 s | çok dosyalı debugger (PY_START ile tembel); tamamlama 13,5 ms |
| Aşama 4 | 0,160 s | 0,151 s | 0,37–0,38 s | koşullu bp (10⁶): 0,37 s vs bdb 1,02 s; Debug by Expressions adımsız 0,025 s (Run 0,015 s); tamamlama 13,4 ms |
| Aşama 5 | 0,154 s | 0,149 s | 0,37 s | lab testleri: 20 test sırayla 0,33 s; 4×0,4 s sırayla 1,80 s / paralel 0,46 s; tamamlama 12,5 ms |
| Aşama 6 | 0,166 s | 0,158 s | 0,39 s | koşullu bp (10⁶) 0,41 s; Debug by Expressions adımsız 0,027 s (Run 0,017 s); tamamlama 15,1 ms; ölçüm turu genel olarak ~%5 yavaş (makine yükü) |
| Aşama 6 sonrası | 0,165 s | 0,151 s | 0,38 s | koşullu bp (10⁶) 0,44 s (thread güvenliği; bdb 1,06 s); fark testi 146×7 yol 90 s |
| Açıklama seferberliği | 0,160 s | 0,150 s | 0,27 s | koşullu bp (10⁶) 0,435 s (bdb 1,04 s); Debug by Expressions adımsız 0,026 s; fark testi 155×7 yol 98 s; print seli uygulama self-test'inde ölçüldü |
| v1.0 | 0,168 s | 0,152 s | 0,22 s | koşullu bp (10⁶) 0,443 s (bdb 1,05 s); Debug by Expressions adımsız 0,025 s; sel stres 15 senaryo × 100 tur; 5.000 satır: tuş 17 ms, tamamlama 47 ms |
