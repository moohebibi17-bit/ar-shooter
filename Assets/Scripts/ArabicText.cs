using System.Collections.Generic;
using System.Text;

namespace ArShooter
{
    /// <summary>
    /// Unity's UI Text neither joins Arabic letters nor lays text out right to left.
    /// Fix() turns logical Arabic text into the joined glyphs (Unicode presentation
    /// forms) in visual order, so a plain left-to-right Text shows it correctly.
    /// Keep labels on one line: wrapped lines would come out in the wrong order.
    /// </summary>
    public static class ArabicText
    {
        // letter -> { final, initial, medial } presentation forms; 0 = form does not exist.
        // The isolated form is the letter itself (the bundled font lacks isolated forms).
        static readonly Dictionary<char, char[]> Forms = new Dictionary<char, char[]>
        {
            { '\u0621', new[] { '\0', '\0', '\0' } },             // ء
            { '\u0622', new[] { '\uFE82', '\0', '\0' } },         // آ
            { '\u0623', new[] { '\uFE84', '\0', '\0' } },         // أ
            { '\u0624', new[] { '\uFE86', '\0', '\0' } },         // ؤ
            { '\u0625', new[] { '\uFE88', '\0', '\0' } },         // إ
            { '\u0626', new[] { '\uFE8A', '\uFE8B', '\uFE8C' } }, // ئ
            { '\u0627', new[] { '\uFE8E', '\0', '\0' } },         // ا
            { '\u0628', new[] { '\uFE90', '\uFE91', '\uFE92' } }, // ب
            { '\u0629', new[] { '\uFE94', '\0', '\0' } },         // ة
            { '\u062A', new[] { '\uFE96', '\uFE97', '\uFE98' } }, // ت
            { '\u062B', new[] { '\uFE9A', '\uFE9B', '\uFE9C' } }, // ث
            { '\u062C', new[] { '\uFE9E', '\uFE9F', '\uFEA0' } }, // ج
            { '\u062D', new[] { '\uFEA2', '\uFEA3', '\uFEA4' } }, // ح
            { '\u062E', new[] { '\uFEA6', '\uFEA7', '\uFEA8' } }, // خ
            { '\u062F', new[] { '\uFEAA', '\0', '\0' } },         // د
            { '\u0630', new[] { '\uFEAC', '\0', '\0' } },         // ذ
            { '\u0631', new[] { '\uFEAE', '\0', '\0' } },         // ر
            { '\u0632', new[] { '\uFEB0', '\0', '\0' } },         // ز
            { '\u0633', new[] { '\uFEB2', '\uFEB3', '\uFEB4' } }, // س
            { '\u0634', new[] { '\uFEB6', '\uFEB7', '\uFEB8' } }, // ش
            { '\u0635', new[] { '\uFEBA', '\uFEBB', '\uFEBC' } }, // ص
            { '\u0636', new[] { '\uFEBE', '\uFEBF', '\uFEC0' } }, // ض
            { '\u0637', new[] { '\uFEC2', '\uFEC3', '\uFEC4' } }, // ط
            { '\u0638', new[] { '\uFEC6', '\uFEC7', '\uFEC8' } }, // ظ
            { '\u0639', new[] { '\uFECA', '\uFECB', '\uFECC' } }, // ع
            { '\u063A', new[] { '\uFECE', '\uFECF', '\uFED0' } }, // غ
            { '\u0640', new[] { '\u0640', '\u0640', '\u0640' } }, // ـ
            { '\u0641', new[] { '\uFED2', '\uFED3', '\uFED4' } }, // ف
            { '\u0642', new[] { '\uFED6', '\uFED7', '\uFED8' } }, // ق
            { '\u0643', new[] { '\uFEDA', '\uFEDB', '\uFEDC' } }, // ك
            { '\u0644', new[] { '\uFEDE', '\uFEDF', '\uFEE0' } }, // ل
            { '\u0645', new[] { '\uFEE2', '\uFEE3', '\uFEE4' } }, // م
            { '\u0646', new[] { '\uFEE6', '\uFEE7', '\uFEE8' } }, // ن
            { '\u0647', new[] { '\uFEEA', '\uFEEB', '\uFEEC' } }, // ه
            { '\u0648', new[] { '\uFEEE', '\0', '\0' } },         // و
            { '\u0649', new[] { '\uFEF0', '\0', '\0' } },         // ى
            { '\u064A', new[] { '\uFEF2', '\uFEF3', '\uFEF4' } }, // ي
        };

        // alef variant -> { isolated, final } lam-alef ligature
        static readonly Dictionary<char, char[]> LamAlef = new Dictionary<char, char[]>
        {
            { '\u0622', new[] { '\uFEF5', '\uFEF6' } },
            { '\u0623', new[] { '\uFEF7', '\uFEF8' } },
            { '\u0625', new[] { '\uFEF9', '\uFEFA' } },
            { '\u0627', new[] { '\uFEFB', '\uFEFC' } },
        };

        static bool IsArabic(char c) => Forms.ContainsKey(c);
        static bool JoinsNext(char c) => Forms.TryGetValue(c, out var f) && f[1] != '\0';
        static bool JoinsPrev(char c) => Forms.TryGetValue(c, out var f) && f[0] != '\0';
        static bool IsMark(char c) => c >= '\u064B' && c <= '\u0652';
        static bool IsRtl(char c) => (c >= '\u0600' && c <= '\u06FF') || (c >= '\uFE70' && c <= '\uFEFF');
        static bool IsLtr(char c) => (char.IsLetterOrDigit(c) && !IsRtl(c)) || c == '%';

        public static string Fix(string text)
        {
            if (string.IsNullOrEmpty(text)) return text;
            var chars = new List<char>();
            foreach (var c in text) if (!IsMark(c)) chars.Add(c);

            // 1) shape: pick each letter's joined form
            var shaped = new StringBuilder();
            for (int i = 0; i < chars.Count; i++)
            {
                char c = chars[i];
                if (!IsArabic(c)) { shaped.Append(c); continue; }
                bool prev = i > 0 && JoinsNext(chars[i - 1]);
                char next = i + 1 < chars.Count ? chars[i + 1] : '\0';

                if (c == '\u0644' && LamAlef.TryGetValue(next, out var la))
                {
                    shaped.Append(prev ? la[1] : la[0]);
                    i++;
                    continue;
                }
                bool nxt = JoinsNext(c) && JoinsPrev(next);
                var f = Forms[c];
                char form = c;
                if (prev && nxt) form = f[2];
                else if (prev && f[0] != '\0') form = f[0];
                else if (nxt) form = f[1];
                shaped.Append(form);
            }

            // 2) reorder for display: reverse everything, then put left-to-right
            //    runs (numbers, Latin words) back in their own order.
            var s = shaped.ToString();
            var rev = new char[s.Length];
            for (int i = 0; i < s.Length; i++) rev[i] = Mirror(s[s.Length - 1 - i]);
            int k = 0;
            while (k < rev.Length)
            {
                if (!IsLtr(rev[k])) { k++; continue; }
                int start = k;
                int end = k;
                // a run may contain inner separators: 24 / 90, 0:42, 1.5, 90Hz
                while (end + 1 < rev.Length &&
                       (IsLtr(rev[end + 1]) ||
                        (IsInner(rev[end + 1]) && end + 2 < rev.Length && LtrAhead(rev, end + 2))))
                    end++;
                System.Array.Reverse(rev, start, end - start + 1);
                for (int m = start; m <= end; m++) rev[m] = UnmirrorInLtr(rev[m]);
                k = end + 1;
            }
            return new string(rev);
        }

        static bool IsInner(char c) => c == ' ' || c == '/' || c == ':' || c == '.' || c == '%' || c == '-' || c == '×' || c == ',';
        static bool LtrAhead(char[] a, int i)
        {
            while (i < a.Length && IsInner(a[i])) i++;
            return i < a.Length && IsLtr(a[i]);
        }
        static char Mirror(char c)
        {
            switch (c)
            {
                case '(': return ')';
                case ')': return '(';
                case '[': return ']';
                case ']': return '[';
                case '<': return '>';
                case '>': return '<';
                default: return c;
            }
        }
        static char UnmirrorInLtr(char c) => Mirror(c);
    }
}
