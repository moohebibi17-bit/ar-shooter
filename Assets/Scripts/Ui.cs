using System;
using UnityEngine;
using UnityEngine.Events;
using UnityEngine.EventSystems;
using UnityEngine.UI;

namespace ArShooter
{
    /// <summary>Builds the interface from code: colors, fonts, panels, buttons and labels.</summary>
    public static class Ui
    {
        public static readonly Color Bg = Hex(0x0E1114);
        public static readonly Color Panel = Hex(0x171C21);
        public static readonly Color Line = Hex(0x262D34);
        public static readonly Color Accent = Hex(0xFF8A3D);
        public static readonly Color OnAccent = Hex(0x1A0E05);
        public static readonly Color Text = Hex(0xE8ECEF);
        public static readonly Color Muted = Hex(0x9AA6B2);
        public static readonly Color Green = Hex(0x4CC38A);
        public static readonly Color Red = Hex(0xFF5A4E);
        public static readonly Color Glass = new Color(0.055f, 0.067f, 0.078f, 0.72f);

        public static Color Hex(int rgb) =>
            new Color(((rgb >> 16) & 255) / 255f, ((rgb >> 8) & 255) / 255f, (rgb & 255) / 255f, 1f);

        static Font font;
        public static Font Font => font != null ? font : (font = Resources.Load<Font>("Fonts/Almarai-Bold"));

        static Sprite rounded, circle;
        /// <summary>A white rounded rectangle that stretches without blurring its corners.</summary>
        public static Sprite Rounded => rounded != null ? rounded : (rounded = MakeSprite(64, 22, true));
        public static Sprite Circle => circle != null ? circle : (circle = MakeSprite(128, 64, false));

        static Sprite MakeSprite(int size, int radius, bool sliced)
        {
            var tex = new Texture2D(size, size, TextureFormat.RGBA32, false) { filterMode = FilterMode.Bilinear, wrapMode = TextureWrapMode.Clamp };
            var px = new Color32[size * size];
            for (int y = 0; y < size; y++)
                for (int x = 0; x < size; x++)
                {
                    float cx = Mathf.Clamp(x + 0.5f, radius, size - radius);
                    float cy = Mathf.Clamp(y + 0.5f, radius, size - radius);
                    float d = Vector2.Distance(new Vector2(x + 0.5f, y + 0.5f), new Vector2(cx, cy));
                    byte a = (byte)(Mathf.Clamp01(radius - d + 0.5f) * 255);
                    px[y * size + x] = new Color32(255, 255, 255, a);
                }
            tex.SetPixels32(px);
            tex.Apply(false, true);
            var border = sliced ? new Vector4(radius, radius, radius, radius) : Vector4.zero;
            return Sprite.Create(tex, new Rect(0, 0, size, size), new Vector2(0.5f, 0.5f), 100, 0, SpriteMeshType.FullRect, border);
        }

        // ---------- layout ----------

        public static RectTransform Node(Transform parent, string name)
        {
            var go = new GameObject(name, typeof(RectTransform));
            go.transform.SetParent(parent, false);
            return (RectTransform)go.transform;
        }

        /// <summary>Pins a box to a point of its parent. (ax, ay) = 0..1 point of the parent
        /// and of the box; (x, y) = offset in reference pixels; (w, h) = size.</summary>
        public static RectTransform Place(RectTransform rt, float ax, float ay, float x, float y, float w, float h)
        {
            rt.anchorMin = rt.anchorMax = rt.pivot = new Vector2(ax, ay);
            rt.anchoredPosition = new Vector2(x, y);
            rt.sizeDelta = new Vector2(w, h);
            return rt;
        }

        public static RectTransform Fill(RectTransform rt, float left = 0, float right = 0, float top = 0, float bottom = 0)
        {
            rt.anchorMin = Vector2.zero;
            rt.anchorMax = Vector2.one;
            rt.pivot = new Vector2(0.5f, 0.5f);
            rt.offsetMin = new Vector2(left, bottom);
            rt.offsetMax = new Vector2(-right, -top);
            return rt;
        }

        // ---------- pieces ----------

        public static Canvas MakeCanvas(string name, int order)
        {
            var go = new GameObject(name, typeof(Canvas), typeof(CanvasScaler), typeof(GraphicRaycaster));
            var canvas = go.GetComponent<Canvas>();
            canvas.renderMode = RenderMode.ScreenSpaceOverlay;
            canvas.sortingOrder = order;
            var scaler = go.GetComponent<CanvasScaler>();
            scaler.uiScaleMode = CanvasScaler.ScaleMode.ScaleWithScreenSize;
            scaler.referenceResolution = new Vector2(844, 390);
            scaler.screenMatchMode = CanvasScaler.ScreenMatchMode.MatchWidthOrHeight;
            scaler.matchWidthOrHeight = 1f;
            return canvas;
        }

        public static Image Box(Transform parent, string name, Color color, Sprite sprite = null)
        {
            var rt = Node(parent, name);
            var img = rt.gameObject.AddComponent<Image>();
            img.sprite = sprite != null ? sprite : Rounded;
            img.type = img.sprite == Rounded ? Image.Type.Sliced : Image.Type.Simple;
            img.pixelsPerUnitMultiplier = 2f; // corner radius 11 px
            img.color = color;
            img.raycastTarget = false;
            return img;
        }

        public static Text Label(Transform parent, string text, int size, Color color, TextAnchor align = TextAnchor.MiddleRight)
        {
            var rt = Node(parent, "Label");
            var t = rt.gameObject.AddComponent<Text>();
            t.font = Font;
            t.fontSize = size;
            t.color = color;
            t.alignment = align;
            t.horizontalOverflow = HorizontalWrapMode.Overflow;
            t.verticalOverflow = VerticalWrapMode.Overflow;
            t.raycastTarget = false;
            Set(t, text);
            return t;
        }

        /// <summary>Sets Arabic text so it shows joined and right to left.</summary>
        public static void Set(Text t, string text) => t.text = ArabicText.Fix(text);

        public static Button Button(Transform parent, string text, Color bg, Color fg, int size, UnityAction onClick, Sprite sprite = null)
        {
            var img = Box(parent, "Button", bg, sprite);
            img.raycastTarget = true;
            var b = img.gameObject.AddComponent<Button>();
            b.targetGraphic = img;
            var colors = b.colors;
            colors.pressedColor = new Color(0.8f, 0.8f, 0.8f, 1f);
            colors.disabledColor = new Color(1f, 1f, 1f, 0.4f);
            b.colors = colors;
            if (onClick != null) b.onClick.AddListener(onClick);
            if (!string.IsNullOrEmpty(text))
                Fill(Label(img.transform, text, size, fg, TextAnchor.MiddleCenter).rectTransform);
            return b;
        }

        public static HoldButton Hold(Transform parent, string text, Color bg, Color fg, int size)
        {
            var img = Box(parent, "HoldButton", bg, Circle);
            img.raycastTarget = true;
            var h = img.gameObject.AddComponent<HoldButton>();
            if (!string.IsNullOrEmpty(text))
                Fill(Label(img.transform, text, size, fg, TextAnchor.MiddleCenter).rectTransform);
            return h;
        }

        /// <summary>A white ring drawn with a second, smaller circle on top.</summary>
        public static void Ring(Image circleImage, Color ring, Color inside, float width)
        {
            circleImage.color = ring;
            var inner = Box(circleImage.transform, "Inside", inside, Circle);
            Fill(inner.rectTransform, width, width, width, width);
            inner.transform.SetAsFirstSibling();
            // keep the label (if any) above the inside fill
            for (int i = circleImage.transform.childCount - 1; i >= 0; i--)
            {
                var c = circleImage.transform.GetChild(i);
                if (c.GetComponent<Text>() != null) c.SetAsLastSibling();
            }
        }

        /// <summary>A row of options; the chosen one is orange. Returns a function that redraws it.</summary>
        public static Action Segmented(Transform parent, string[] labels, Func<int> current, Action<int> choose, Func<int, bool> enabled, float width, float height, int size)
        {
            var row = Node(parent, "Segmented");
            row.sizeDelta = new Vector2(width, height);
            var layout = row.gameObject.AddComponent<HorizontalLayoutGroup>();
            layout.spacing = 6;
            layout.childForceExpandWidth = true;
            layout.childForceExpandHeight = true;
            layout.childControlWidth = true;
            layout.childControlHeight = true;
            layout.reverseArrangement = true; // first option on the right, as Arabic reads
            var buttons = new Button[labels.Length];
            Action redraw = null;
            for (int i = 0; i < labels.Length; i++)
            {
                int idx = i;
                buttons[i] = Button(row, labels[i], Line, Text, size, () => { choose(idx); redraw(); });
            }
            redraw = () =>
            {
                for (int i = 0; i < buttons.Length; i++)
                {
                    bool on = current() == i;
                    buttons[i].interactable = enabled == null || enabled(i);
                    ((Image)buttons[i].targetGraphic).color = on ? Accent : Line;
                    buttons[i].GetComponentInChildren<Text>().color = on ? OnAccent : Text;
                }
            };
            redraw();
            return redraw;
        }

        public static Slider Slider(Transform parent, float min, float max, float value, UnityAction<float> onChange)
        {
            var root = Node(parent, "Slider");
            root.sizeDelta = new Vector2(300, 28);
            var slider = root.gameObject.AddComponent<Slider>();
            var track = Box(root, "Track", Line);
            Fill(track.rectTransform, 0, 0, 10, 10);
            var fillArea = Node(root, "FillArea");
            Fill(fillArea, 0, 0, 10, 10);
            var fill = Box(fillArea, "Fill", Accent);
            Fill(fill.rectTransform);
            var handleArea = Node(root, "HandleArea");
            Fill(handleArea, 12, 12, 0, 0);
            var handle = Box(handleArea, "Handle", Text, Circle);
            handle.rectTransform.sizeDelta = new Vector2(24, 0);
            handle.raycastTarget = true;
            slider.fillRect = fill.rectTransform;
            slider.handleRect = handle.rectTransform;
            slider.targetGraphic = handle;
            slider.direction = UnityEngine.UI.Slider.Direction.RightToLeft;
            slider.minValue = min;
            slider.maxValue = max;
            slider.wholeNumbers = true;
            slider.value = value;
            slider.onValueChanged.AddListener(onChange);
            return slider;
        }

        public static void EnsureEventSystem()
        {
            if (EventSystem.current != null) return;
            var go = new GameObject("EventSystem", typeof(EventSystem), typeof(StandaloneInputModule));
            UnityEngine.Object.DontDestroyOnLoad(go);
        }
    }

    /// <summary>A button that reports whether a finger is on it (for automatic fire).</summary>
    public class HoldButton : MonoBehaviour, IPointerDownHandler, IPointerUpHandler
    {
        public bool Held { get; private set; }
        public event Action Pressed;

        public void OnPointerDown(PointerEventData e) { Held = true; Pressed?.Invoke(); }
        public void OnPointerUp(PointerEventData e) { Held = false; }
        void OnDisable() { Held = false; }
    }
}
