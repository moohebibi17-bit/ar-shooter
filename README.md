# AR Shooter

لعبة تيري للتيليفون (أندرويد، ومن بعد آيفون). مكتوبة بـ **Godot 4.8**.

## واش كاين ضرك

- **الصفحة الرئيسية**: التدريب (بلا كاميرا ولا بالكاميرا)، والروم مع صحابك.
- **التدريب**: بلا كاميرا. أهداف تطلع في كل جيهة (360°)، 60 ثانية.
  - دوّر بالتيليفون (الجيروسكوب)، ولا مرّر صبعك على الشاشة.
  - زر الإيم على اليسار، زر الضرب على اليمين، ريلود، نيدة، وسلاحين (رشاش ومسدس).
- **الروم**: تلعبو في نفس البلاصة على نفس الويفي. واحد يدير روم ويعطي الكود، لوخرين يدخلو.
  - سولو ضد سولو، سولو ضد سكواد، ديو ضد سكواد (سكواد = 4 على الأكثر).
  - قبل الماتش: اختيار زيادة حواجز.
  - الصحة ترجع وحدها بعد 10 ثواني بلا ضرب.
  - اللوت: ذخيرة ونيدات برك. لازم تمشي ليه وتقرّب الكاميرا (حوالي 30–40 سنتيم).
  - النيدة: شد الزر تشوف وين تطيح، طلق باش ترميها.
- **ARCore**: الكاميرا تعرف وين راك في البيت (يحتاج «Google Play Services for AR»).
- **الإعدادات**: الفريمات 30 / 45 / 60 / 90، الحساسية، الصوت، الفيبرور، توفير البطارية.
- **التحديثات**: كي تخرج نسخة جديدة، تبان شريطة خضرا في الرئيسية. اضغط عليها، يتحمّل الـ APK، وثبّتو فوق القديم.

## كيفاش تثبّتها على التيليفون

1. حمّل `ArShooter.apk`.
2. افتحو، وكي يسقسيك، اسمح بـ «تثبيت تطبيقات من مصادر غير معروفة».
3. ثبّت.

## التحديثات كيفاش تخدم

- الـ APK الجديد يتحط في الفرع `builds` تاع هذا الريبو، مع `latest.json` (رقم النسخة).
- التطبيق يقرا `latest.json` كي يتحل. إذا الرقم أكبر من تاعو، يوريك الشريطة الخضرا.
- **لازم الريبو يكون عام (Public)** باش التيليفون يقدر يحمّل.
- **لازم كل نسخة تتوقّع (signed) بنفس المفتاح** `release.keystore`. إذا ضاع المفتاح، التحديث ما يتثبتش فوق القديم: لازم تنحّي اللعبة وتثبّتها من جديد. خبّي المفتاح في بلاصة آمنة، ماشي في git.

## بناء نسخة جديدة (للمطوّر)

```
GODOT=/path/to/godot tools/build_apk.sh           # يبني وينشر
GODOT=/path/to/godot tools/build_apk.sh --local   # يبني برك
```

يحتاج: Godot 4.8 مع Android export templates (وحتى `android_source.zip` للبناء بـ Gradle)، Java 21، و Android SDK (platform 36، build-tools، NDK) مسجّل في إعدادات Godot.

البلوقين تاع ARCore في `android-plugin/`. بعد أي تبديل فيه:

```
cd android-plugin && ./gradlew assembleRelease copyAar
```

## السيرفر (البروفايل، الصحاب، والروم بالبيانات)

الكود في `server/` (Node.js). يحفظ اللاعبين في Supabase.

1. **Supabase**: دير مشروع، وفي SQL Editor شغّل `server/schema.sql`.
2. **Render**: New → Web Service → الريبو هذا (Public Git repository).
   - Root Directory: `server`
   - Build: `npm install` · Start: `node index.js` · Plan: Free
   - Environment: `SUPABASE_URL` و `SUPABASE_KEY` (الـ service_role key، **سرّي**: يتحط غير في Render).
3. العنوان تاع السيرفر (`wss://….onrender.com`) يتحط في `latest.json` في الفرع `builds` تحت `"server"`. اللعبة تقراه وحدها.
4. **الحسابات (Sign in with Google)**: في Google Cloud Console دير OAuth client تاع Android
   (`com.arshooter.game` + الـ SHA-1 تاع المفتاح) و OAuth client تاع Web.
   - الـ Web client ID يتحط في Render تحت `GOOGLE_CLIENT_ID`، وفي `latest.json` تحت `"google"`.
   - ما دام ماهوش محطوط، اللعب بالإنترنت يخدم بلا حساب كيما قبل.

## الملفات

- `scripts/app.gd`: الرئيسية والإعدادات
- `scripts/training.gd`: وضع التدريب (وقاعدة الكاميرا والماتش)
- `scripts/match.gd`: الماتش في الروم
- `scripts/net.gd`: الشبكة (الروم، الفرق، اللوت)
- `scripts/ar_tracker.gd`: يقرا ARCore من البلوقين
- `scripts/online.gd`: الاتصال بالسيرفر (البروفايل، الصحاب، العروض)
- `scripts/relay_peer.gd`: الروم بالبيانات عبر السيرفر
- `scripts/weapon.gd`: السلاح (المخزن، الريلود، السرعة)
- `scripts/settings.gd`، `scripts/sfx.gd`، `scripts/updater.gd`: الإعدادات، الصوت، التحديثات
- `scripts/ui.gd`: الألوان وأدوات الواجهة
- `fonts/`: خط Almarai (رخصة OFL)
