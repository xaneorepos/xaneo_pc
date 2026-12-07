#include "notification_popup.h"

#include <windows.h>

#include <commctrl.h>
#include <d2d1.h>
#include <dwrite_3.h>
#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>
#include <gdiplus.h>
#include <windowsx.h>
#include <wrl/client.h>

#include <algorithm>
#include <cmath>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace {
using Map = flutter::EncodableMap;
using Value = flutter::EncodableValue;
using Gdiplus::Color;
using Gdiplus::Graphics;
using Gdiplus::RectF;
using Microsoft::WRL::ComPtr;
constexpr wchar_t kClassName[] = L"XaneoNotificationPopup";
constexpr UINT_PTR kAnimationTimer = 1;
constexpr UINT kAnimationInterval = 16;
constexpr UINT kIdleInterval = 50;
constexpr int kCanvasWidth = 344;
constexpr int kCanvasHeight = 110;
constexpr COLORREF kTransparent = RGB(1, 0, 1);
constexpr wchar_t kIconFont[] =
    L"data/flutter_assets/packages/font_awesome_flutter/lib/fonts/"
    L"Font-Awesome-7-Free-Solid-900.otf";

std::string Field(const Map &data, const char *key) {
  const auto item = data.find(Value(key));
  const auto *value =
      item == data.end() ? nullptr : std::get_if<std::string>(&item->second);
  return value ? *value : std::string();
}

struct Palette {
  Color surface{23, 25, 30};
  Color border{65, 69, 80};
  Color text{245, 246, 249};
  Color secondary{201, 206, 216};
  Color muted{129, 136, 150};
  Color control{41, 46, 55};
  Color entry{37, 41, 50};
  Color accent{61, 93, 150};
  Color on_accent{246, 248, 251};
  Color logo{255, 255, 255};
  Color error_tint{49, 35, 40};
  Color error_text{255, 215, 220};
};

Palette ReadPalette(const Map &notice) {
  Palette palette;
  const auto item = notice.find(Value("palette"));
  const auto *colors =
      item == notice.end() ? nullptr : std::get_if<Map>(&item->second);
  if (!colors)
    return palette;
  const auto read = [colors](const char *key, Color &color) {
    const auto item = colors->find(Value(key));
    if (item == colors->end())
      return;
    const auto *rgb = std::get_if<int32_t>(&item->second);
    if (!rgb || *rgb < 0 || *rgb > 0x00ffffff)
      return;
    // Keep theme colors distinct from the layered window's transparency key.
    const auto opaque = *rgb == 0x00010001 ? 0x00010002 : *rgb;
    color = Color(0xff000000u | static_cast<DWORD>(opaque));
  };
  read("surface", palette.surface);
  read("border", palette.border);
  read("text", palette.text);
  read("secondary", palette.secondary);
  read("muted", palette.muted);
  read("control", palette.control);
  read("entry", palette.entry);
  read("accent", palette.accent);
  read("on_accent", palette.on_accent);
  read("logo", palette.logo);
  read("error_tint", palette.error_tint);
  read("error_text", palette.error_text);
  return palette;
}

COLORREF ToColorRef(Color color) {
  return RGB(color.GetRed(), color.GetGreen(), color.GetBlue());
}

std::wstring Wide(const std::string &value) {
  if (value.empty())
    return {};
  const int count = MultiByteToWideChar(
      CP_UTF8, 0, value.data(), static_cast<int>(value.size()), nullptr, 0);
  std::wstring result(count, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.data(), static_cast<int>(value.size()),
                      result.data(), count);
  return result;
}

std::vector<std::wstring> FontPaths(const Map &data) {
  const auto item = data.find(Value("font_paths"));
  const auto *paths = item == data.end()
                          ? nullptr
                          : std::get_if<flutter::EncodableList>(&item->second);
  std::vector<std::wstring> result;
  if (!paths)
    return result;
  for (const auto &entry : *paths) {
    const auto *path = std::get_if<std::string>(&entry);
    if (!path || path->empty())
      continue;
    const auto wide = Wide(*path);
    const DWORD size = GetFullPathNameW(wide.c_str(), 0, nullptr, nullptr);
    if (!size)
      continue;
    std::wstring full(size, L'\0');
    const auto length =
        GetFullPathNameW(wide.c_str(), size, full.data(), nullptr);
    if (!length || length >= size)
      continue;
    full.resize(length);
    result.push_back(std::move(full));
  }
  return result;
}

std::string Utf8(const std::wstring &value) {
  if (value.empty())
    return {};
  const auto size = static_cast<int>(value.size());
  const int count = WideCharToMultiByte(CP_UTF8, 0, value.data(), size, nullptr,
                                        0, nullptr, nullptr);
  std::string result(count, '\0');
  WideCharToMultiByte(CP_UTF8, 0, value.data(), size, result.data(), count,
                      nullptr, nullptr);
  return result;
}

void Round(Graphics &graphics, const RectF &rect, float radius, Color fill,
           std::optional<Color> stroke = std::nullopt) {
  const float d = radius * 2;
  Gdiplus::GraphicsPath path;
  path.AddArc(rect.X, rect.Y, d, d, 180, 90);
  path.AddArc(rect.GetRight() - d, rect.Y, d, d, 270, 90);
  path.AddArc(rect.GetRight() - d, rect.GetBottom() - d, d, d, 0, 90);
  path.AddArc(rect.X, rect.GetBottom() - d, d, d, 90, 90);
  path.CloseFigure();
  Gdiplus::SolidBrush brush(fill);
  graphics.FillPath(&brush, &path);
  if (stroke) {
    Gdiplus::Pen outline(*stroke, 1);
    graphics.DrawPath(&outline, &path);
  }
}

void Text(Graphics &graphics, const std::wstring &text, const RectF &rect,
          Color color, bool bold = false, bool centered = false) {
  Gdiplus::Font font(L"Segoe UI", 13,
                     bold ? Gdiplus::FontStyleBold : Gdiplus::FontStyleRegular,
                     Gdiplus::UnitPixel);
  Gdiplus::StringFormat format;
  format.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);
  format.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
  format.SetLineAlignment(Gdiplus::StringAlignmentCenter);
  if (centered)
    format.SetAlignment(Gdiplus::StringAlignmentCenter);
  Gdiplus::SolidBrush brush(color);
  graphics.DrawString(text.c_str(), static_cast<int>(text.size()), &font, rect,
                      &format, &brush);
}

enum class Action { none, reply, open, close, accept, decline, send };

struct TextRun {
  std::wstring text;
  RectF bounds;
  Color color;
  bool bold;
  bool centered;
  bool icon = false;
};
} // namespace

class NotificationPopup::Impl {
public:
  explicit Impl(flutter::BinaryMessenger *messenger)
      : channel_(messenger, "xaneo/windows_notification",
                 &flutter::StandardMethodCodec::GetInstance()) {
    Gdiplus::GdiplusStartupInput input;
    if (Gdiplus::GdiplusStartup(&graphics_, &input, nullptr) == Gdiplus::Ok) {
      // Cache the small notification rendition and release the full-size PNG.
      Gdiplus::Bitmap original(L"data/flutter_assets/assets/logo.png");
      if (original.GetLastStatus() == Gdiplus::Ok) {
        const auto width = static_cast<float>(original.GetWidth());
        const auto height = static_cast<float>(original.GetHeight());
        const auto scale = 96 / std::max(width, height);
        const auto cached_width =
            std::max(1, static_cast<int>(std::lround(width * scale)));
        const auto cached_height =
            std::max(1, static_cast<int>(std::lround(height * scale)));
        logo_ = std::make_unique<Gdiplus::Bitmap>(cached_width, cached_height,
                                                  PixelFormat32bppPARGB);
        Graphics resize(logo_.get());
        resize.SetInterpolationMode(
            Gdiplus::InterpolationModeHighQualityBicubic);
        resize.DrawImage(&original, 0, 0, cached_width, cached_height);
      }
    }
    channel_.SetMethodCallHandler([this](const auto &call, auto result) {
      const auto *args =
          call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr;
      if (call.method_name() == "show" && args) {
        result->Success(Value(Show(*args)));
      } else if (call.method_name() == "dismiss_call" && args) {
        if (is_call_ && Field(notice_, "call_id") == Field(*args, "call_id"))
          Close();
        result->Success();
      } else {
        result->NotImplemented();
      }
    });
  }

  ~Impl() {
    EndReply();
    channel_.SetMethodCallHandler(nullptr);
    if (window_)
      DestroyWindow(window_);
    if (edit_font_)
      DeleteObject(edit_font_);
    if (edit_brush_)
      DeleteObject(edit_brush_);
    logo_.reset();
    if (graphics_)
      Gdiplus::GdiplusShutdown(graphics_);
  }

private:
  bool Show(const Map &notice) {
    if (!graphics_)
      return false;
    if (!window_) {
      WNDCLASSW cls{};
      cls.lpfnWndProc = Dispatch;
      cls.hInstance = GetModuleHandle(nullptr);
      cls.hCursor = LoadCursor(nullptr, IDC_ARROW);
      cls.lpszClassName = kClassName;
      RegisterClassW(&cls);
      window_ = CreateWindowExW(WS_EX_LAYERED | WS_EX_NOACTIVATE |
                                    WS_EX_TOOLWINDOW | WS_EX_TOPMOST,
                                kClassName, kClassName, WS_POPUP, 0, 0, 0, 0,
                                nullptr, nullptr, cls.hInstance, this);
      if (!window_)
        return false;
      SetLayeredWindowAttributes(window_, kTransparent, 255,
                                 LWA_COLORKEY | LWA_ALPHA);
    }

    EndReply();
    notice_ = notice;
    palette_ = ReadPalette(notice);
    auto family = Wide(Field(notice, "font_family"));
    if (family.empty())
      family = L"Segoe UI";
    auto paths = FontPaths(notice);
    if (family != font_family_ || paths != font_paths_) {
      font_family_ = std::move(family);
      font_paths_ = std::move(paths);
      resolved_font_family_ = font_family_;
      font_collection_.Reset();
      text_formats_[0].Reset();
      text_formats_[1].Reset();
    }
    is_call_ = Field(notice, "type") == "call_incoming";
    title_ = Wide(Field(notice, "title"));
    title_width_ = MeasureTitle();
    body_ = Wide(Field(notice, "body"));
    std::replace(body_.begin(), body_.end(), L'\n', L' ');
    std::replace(body_.begin(), body_.end(), L'\r', L' ');
    hover_ = false;
    leave_at_ = 0;
    tooltip_ = false;
    hovered_action_ = Action::none;
    phase_ = Phase::opening;
    started_ = GetTickCount64();
    expires_ = started_ + 5000;
    BOOL animate = TRUE;
    SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &animate, 0);
    animate_ = animate != FALSE;
    RECT work{};
    if (!SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0))
      return false;
    scale_ = static_cast<float>(GetDpiForSystem()) / 96.0f;
    const auto width = Pixels(kCanvasWidth);
    const auto height = Pixels(kCanvasHeight);
    SetWindowPos(window_, HWND_TOPMOST,
                 work.left + (work.right - work.left - width) / 2, work.top,
                 width, height, SWP_NOACTIVATE);
    if (!SetTimer(window_, kAnimationTimer, kAnimationInterval, nullptr))
      return false;
    ShowWindow(window_, SW_SHOWNOACTIVATE);
    InvalidateRect(window_, nullptr, FALSE);
    return true;
  }

  int Pixels(float units) const {
    return static_cast<int>(std::lround(units * scale_));
  }
  float Width() const { return is_call_ ? 292.0f : 320.0f; }

  float Progress(ULONGLONG now) const {
    if (phase_ == Phase::steady)
      return 1;
    const auto duration = phase_ == Phase::opening ? 380.0f : 240.0f;
    const float t =
        animate_ ? std::min(1.0f, static_cast<float>(now - started_) / duration)
                 : 1;
    const float eased = 1 - (1 - t) * (1 - t) * (1 - t);
    return phase_ == Phase::opening ? eased : 1 - eased;
  }

  void Close() {
    if (phase_ == Phase::hidden || phase_ == Phase::closing)
      return;
    EndReply();
    hover_ = false;
    started_ = GetTickCount64();
    phase_ = Phase::closing;
    SetTimer(window_, kAnimationTimer, kAnimationInterval, nullptr);
  }

  RectF Button(Action action) const {
    const float left = (kCanvasWidth - Width()) / 2;
    switch (action) {
    case Action::accept:
      return {left + Width() - 74, 21, 30, 28};
    case Action::decline:
      return {left + Width() - 38, 21, 30, 28};
    case Action::reply:
    case Action::open:
    case Action::send:
    case Action::close:
      return {left + Width() -
                  (action == Action::reply || action == Action::send ? 74 : 38),
              21, 30, 28};
    default:
      return {};
    }
  }

  void DrawButton(Graphics &g, Action action, Color bg,
                  std::vector<TextRun> &runs) {
    const auto box = Button(action);
    const Color ink = is_call_ ? Color(246, 248, 251)
                      : action == Action::send
                          ? (CanSend() ? palette_.on_accent : palette_.muted)
                          : palette_.text;
    if (hovered_action_ == action && !(action == Action::send && !CanSend())) {
      const auto mix = [](BYTE channel, BYTE foreground) {
        return static_cast<BYTE>((channel * 9 + foreground) / 10);
      };
      bg = Color(255, mix(bg.GetRed(), ink.GetRed()),
                 mix(bg.GetGreen(), ink.GetGreen()),
                 mix(bg.GetBlue(), ink.GetBlue()));
    }
    Round(g, box, 14, bg);
    const char *key = nullptr;
    switch (action) {
    case Action::reply:
      key = "reply";
      break;
    case Action::open:
      key = "open";
      break;
    case Action::close:
      key = "close";
      break;
    case Action::accept:
      key = "accept";
      break;
    case Action::decline:
      key = "decline";
      break;
    case Action::send:
      key = sending_ ? "sending" : "send";
      break;
    default:
      return;
    }
    const auto item = notice_.find(Value("icons"));
    const auto *icons =
        item == notice_.end() ? nullptr : std::get_if<Map>(&item->second);
    if (icons) {
      const auto glyph = icons->find(Value(key));
      const auto *code = glyph == icons->end()
                             ? nullptr
                             : std::get_if<int32_t>(&glyph->second);
      if (code && *code >= 0xe000 && *code <= 0xf8ff && PrepareIconFormat()) {
        runs.push_back({std::wstring(1, static_cast<wchar_t>(*code)), box, ink,
                        false, true, true});
        return;
      }
    }
    const float x = box.X + box.Width / 2;
    const float y = box.Y + box.Height / 2;
    Gdiplus::Pen pen(ink, is_call_ ? 2.8f : 1.65f);
    pen.SetStartCap(Gdiplus::LineCapRound);
    pen.SetEndCap(Gdiplus::LineCapRound);
    pen.SetLineJoin(Gdiplus::LineJoinRound);
    if (action == Action::accept || action == Action::decline) {
      // The angled receiver and horizontal receiver remain distinct without
      // color.
      if (action == Action::accept) {
        const Gdiplus::PointF points[] = {{x - 5, y - 6}, {x - 5, y - 2},
                                          {x - 2, y + 2}, {x + 2, y + 5},
                                          {x + 6, y + 5}, {x + 6, y + 3}};
        g.DrawLines(&pen, points, 6);
      } else {
        const Gdiplus::PointF points[] = {{x - 7, y + 3}, {x - 7, y},
                                          {x - 3, y - 3}, {x + 3, y - 3},
                                          {x + 7, y},     {x + 7, y + 3}};
        g.DrawLines(&pen, points, 6);
      }
    } else if (action == Action::reply) {
      const Gdiplus::PointF arrow[] = {
          {x - 1, y - 5}, {x - 6, y}, {x - 1, y + 5}};
      g.DrawLines(&pen, arrow, 3);
      Gdiplus::GraphicsPath stroke;
      stroke.AddBezier(x - 5, y, x + 2, y - 1, x + 6, y, x + 6, y + 5);
      g.DrawPath(&pen, &stroke);
    } else if (action == Action::open) {
      const Gdiplus::PointF window[] = {{x, y - 5},
                                        {x - 6, y - 5},
                                        {x - 6, y + 6},
                                        {x + 5, y + 6},
                                        {x + 5, y + 1}};
      const Gdiplus::PointF arrow[] = {
          {x + 1, y - 6}, {x + 6, y - 6}, {x + 6, y - 1}};
      g.DrawLines(&pen, window, 5);
      g.DrawLines(&pen, arrow, 3);
      g.DrawLine(&pen, x, y, x + 6, y - 6);
    } else if (action == Action::send) {
      if (sending_) {
        g.DrawArc(&pen, x - 5, y - 5, 10.0f, 10.0f, 25.0f, 275.0f);
      } else {
        const Gdiplus::PointF plane[] = {{x - 6, y - 2},
                                         {x + 7, y - 6},
                                         {x + 3, y + 7},
                                         {x, y + 1},
                                         {x - 6, y - 2}};
        g.DrawLines(&pen, plane, 5);
        g.DrawLine(&pen, x, y + 1, x + 7, y - 6);
      }
    } else if (action == Action::close) {
      g.DrawLine(&pen, x - 4.5f, y - 4.5f, x + 4.5f, y + 4.5f);
      g.DrawLine(&pen, x - 4.5f, y + 4.5f, x + 4.5f, y - 4.5f);
    }
  }

  bool CanSend() const { return has_reply_text_ && !sending_; }

  const char *TooltipKey() const {
    switch (hovered_action_) {
    case Action::reply:
      return "reply";
    case Action::open:
      return "open";
    case Action::accept:
      return "accept";
    case Action::decline:
      return "decline";
    case Action::close:
      return "cancel";
    case Action::send:
      return "send";
    default:
      return nullptr;
    }
  }

  ComPtr<IDWriteFontCollection1>
  LoadCollection(const std::vector<std::wstring> &paths) {
    ComPtr<IDWriteFactory5> factory;
    ComPtr<IDWriteFontSetBuilder1> builder;
    if (FAILED(font_factory_.As(&factory)) ||
        FAILED(factory->CreateFontSetBuilder(builder.GetAddressOf())))
      return {};

    for (const auto &path : paths) {
      ComPtr<IDWriteFontFile> file;
      if (SUCCEEDED(factory->CreateFontFileReference(path.c_str(), nullptr,
                                                     file.GetAddressOf()))) {
        builder->AddFontFile(file.Get());
      }
    }
    ComPtr<IDWriteFontSet> set;
    ComPtr<IDWriteFontCollection1> collection;
    if (FAILED(builder->CreateFontSet(set.GetAddressOf())) ||
        set->GetFontCount() == 0 ||
        FAILED(factory->CreateFontCollectionFromFontSet(
            set.Get(), collection.GetAddressOf())))
      return {};
    return collection;
  }

  void LoadFontCollection() {
    if (font_paths_.empty())
      return;
    auto collection = LoadCollection(font_paths_);
    if (!collection)
      return;
    UINT32 index = 0;
    BOOL found = FALSE;
    collection->FindFamilyName(font_family_.c_str(), &index, &found);
    if (!found) {
      // Flutter registers downloaded fonts under aliases. Win32 uses the
      // family name embedded in the font files.
      ComPtr<IDWriteFontFamily> family;
      ComPtr<IDWriteLocalizedStrings> names;
      if (FAILED(static_cast<IDWriteFontCollection *>(collection.Get())
                     ->GetFontFamily(0, family.GetAddressOf())) ||
          FAILED(family->GetFamilyNames(names.GetAddressOf())))
        return;
      UINT32 length = 0;
      if (FAILED(names->GetStringLength(0, &length)))
        return;
      std::wstring name(length + 1, L'\0');
      if (FAILED(names->GetString(0, name.data(), length + 1)))
        return;
      name.resize(length);
      resolved_font_family_ = std::move(name);
    }
    font_collection_ = std::move(collection);
  }

  bool PrepareIconFormat() {
    if (icon_format_)
      return true;
    if (icon_font_attempted_)
      return false;
    icon_font_attempted_ = true;
    if (!PrepareTextFormats())
      return false;
    wchar_t file[MAX_PATH];
    const DWORD length = GetFullPathNameW(kIconFont, MAX_PATH, file, nullptr);
    if (!length || length >= MAX_PATH)
      return false;
    auto collection = LoadCollection({file});
    if (!collection)
      return false;
    ComPtr<IDWriteFontFamily> family;
    ComPtr<IDWriteLocalizedStrings> names;
    UINT32 size = 0;
    if (FAILED(static_cast<IDWriteFontCollection *>(collection.Get())
                   ->GetFontFamily(0, family.GetAddressOf())) ||
        FAILED(family->GetFamilyNames(names.GetAddressOf())) ||
        FAILED(names->GetStringLength(0, &size)))
      return false;
    std::wstring name(size + 1, L'\0');
    if (FAILED(names->GetString(0, name.data(), size + 1)) ||
        FAILED(font_factory_->CreateTextFormat(
            name.c_str(), collection.Get(), DWRITE_FONT_WEIGHT_BLACK,
            DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, 14, L"",
            icon_format_.GetAddressOf())))
      return false;
    icon_format_->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
    icon_format_->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
    return true;
  }

  bool PrepareTextFormats() {
    if (text_formats_[0] && text_formats_[1])
      return true;
    if (!font_factory_ &&
        FAILED(DWriteCreateFactory(
            DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
            reinterpret_cast<IUnknown **>(font_factory_.GetAddressOf())))) {
      return false;
    }
    LoadFontCollection();
    if (!font_collection_) {
      ComPtr<IDWriteFontCollection> system;
      UINT32 index = 0;
      BOOL found = FALSE;
      if (SUCCEEDED(
              font_factory_->GetSystemFontCollection(system.GetAddressOf())) &&
          SUCCEEDED(system->FindFamilyName(resolved_font_family_.c_str(),
                                           &index, &found)) &&
          !found) {
        resolved_font_family_ = L"Segoe UI";
      }
    }
    ComPtr<IDWriteInlineObject> ellipsis;
    for (const bool bold : {false, true}) {
      auto &format = text_formats_[bold];
      format.Reset();
      if (FAILED(font_factory_->CreateTextFormat(
              resolved_font_family_.c_str(), font_collection_.Get(),
              bold ? DWRITE_FONT_WEIGHT_SEMI_BOLD : DWRITE_FONT_WEIGHT_NORMAL,
              DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, 13, L"",
              format.GetAddressOf()))) {
        return false;
      }
      if (!ellipsis)
        font_factory_->CreateEllipsisTrimmingSign(format.Get(),
                                                  ellipsis.GetAddressOf());
      const DWRITE_TRIMMING trimming{DWRITE_TRIMMING_GRANULARITY_CHARACTER, 0,
                                     0};
      format->SetTrimming(&trimming, ellipsis.Get());
      format->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
      format->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
    }
    return true;
  }

  bool PrepareTextRenderer() {
    if (!PrepareTextFormats())
      return false;
    if (text_target_)
      return true;
    ComPtr<ID2D1Factory> drawing;
    if (FAILED(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED,
                                 drawing.GetAddressOf())))
      return false;
    const auto properties = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_SOFTWARE,
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_IGNORE),
        96, 96);
    if (FAILED(drawing->CreateDCRenderTarget(&properties,
                                             text_target_.GetAddressOf())))
      return false;
    text_target_->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
    return true;
  }

  float MeasureTitle() {
    if (title_.empty())
      return 0;
    if ((font_family_ != L"Segoe UI" || !font_paths_.empty()) &&
        PrepareTextFormats()) {
      ComPtr<IDWriteTextLayout> layout;
      DWRITE_TEXT_METRICS metrics{};
      if (SUCCEEDED(font_factory_->CreateTextLayout(
              title_.c_str(), static_cast<UINT32>(title_.size()),
              text_formats_[1].Get(), 4096, 40, layout.GetAddressOf())) &&
          SUCCEEDED(layout->GetMetrics(&metrics))) {
        return metrics.widthIncludingTrailingWhitespace;
      }
    }
    Graphics graphics(window_);
    const Gdiplus::Font font(L"Segoe UI", 13, Gdiplus::FontStyleBold,
                             Gdiplus::UnitPixel);
    RectF measured;
    graphics.MeasureString(title_.c_str(), static_cast<int>(title_.size()),
                           &font, Gdiplus::PointF(0, 0), &measured);
    return measured.Width;
  }

  bool PaintUnicodeText(HDC buffer, const RECT &client, const RectF &capsule,
                        const std::vector<TextRun> &runs) {
    if (!PrepareTextRenderer() ||
        FAILED(text_target_->BindDC(buffer, &client))) {
      return false;
    }
    ComPtr<ID2D1SolidColorBrush> brush;
    if (FAILED(text_target_->CreateSolidColorBrush(D2D1::ColorF(0xffffff),
                                                   brush.GetAddressOf()))) {
      return false;
    }
    text_target_->BeginDraw();
    text_target_->SetTransform(D2D1::Matrix3x2F::Scale(scale_, scale_));
    for (const auto &run : runs) {
      auto *format =
          run.icon ? icon_format_.Get() : text_formats_[run.bold].Get();
      format->SetTextAlignment(run.centered ? DWRITE_TEXT_ALIGNMENT_CENTER
                                            : DWRITE_TEXT_ALIGNMENT_LEADING);
      brush->SetColor(D2D1::ColorF(run.color.GetValue() & 0x00ffffff));
      const auto &rect = run.bounds;
      if (!run.centered) {
        text_target_->PushAxisAlignedClip(D2D1::RectF(capsule.X, capsule.Y,
                                                      capsule.GetRight(),
                                                      capsule.GetBottom()),
                                          D2D1_ANTIALIAS_MODE_ALIASED);
      }
      text_target_->DrawText(
          run.text.c_str(), static_cast<UINT32>(run.text.size()), format,
          D2D1::RectF(rect.X, rect.Y, rect.GetRight(), rect.GetBottom()),
          brush.Get(),
          D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT |
              D2D1_DRAW_TEXT_OPTIONS_CLIP);
      if (!run.centered)
        text_target_->PopAxisAlignedClip();
    }
    if (FAILED(text_target_->EndDraw())) {
      text_target_.Reset();
      return false;
    }
    return true;
  }

  void DrawLogo(Graphics &graphics, const RectF &capsule, float x) const {
    if (!logo_ || logo_->GetLastStatus() != Gdiplus::Ok)
      return;
    const auto width = static_cast<float>(logo_->GetWidth());
    const auto height = static_cast<float>(logo_->GetHeight());
    const auto scale = 28 / std::max(width, height);
    const RectF bounds(x + (28 - width * scale) / 2,
                       capsule.Y + (capsule.Height - height * scale) / 2,
                       width * scale, height * scale);
    if (palette_.logo.GetValue() == 0xffffffffu) {
      graphics.DrawImage(logo_.get(), bounds);
      return;
    }

    Gdiplus::ColorMatrix tint{};
    tint.m[3][3] = 1;
    tint.m[4][0] = palette_.logo.GetRed() / 255.0f;
    tint.m[4][1] = palette_.logo.GetGreen() / 255.0f;
    tint.m[4][2] = palette_.logo.GetBlue() / 255.0f;
    tint.m[4][4] = 1;
    Gdiplus::ImageAttributes attributes;
    attributes.SetColorMatrix(&tint);
    graphics.DrawImage(logo_.get(), bounds, 0, 0, width, height,
                       Gdiplus::UnitPixel, &attributes);
  }

  void Paint(HDC target) {
    RECT client{};
    GetClientRect(window_, &client);
    HDC buffer = CreateCompatibleDC(target);
    if (!buffer)
      return;
    HBITMAP image = CreateCompatibleBitmap(target, client.right, client.bottom);
    if (!image) {
      DeleteDC(buffer);
      return;
    }
    auto previous = SelectObject(buffer, image);
    HBRUSH clear = CreateSolidBrush(kTransparent);
    FillRect(buffer, &client, clear);
    DeleteObject(clear);
    std::vector<TextRun> unicode_runs;
    RectF text_clip;
    {
      Graphics g(buffer);
      g.ScaleTransform(scale_, scale_);
      g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
      g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
      const auto draw_text = [&](const std::wstring &text, const RectF &bounds,
                                 Color color, bool bold = false,
                                 bool centered = false) {
        if (font_family_ != L"Segoe UI" || !font_paths_.empty() ||
            std::any_of(text.begin(), text.end(), [](wchar_t ch) {
              return ch > 0x052f && ch != L'\u2026';
            })) {
          unicode_runs.push_back({text, bounds, color, bold, centered});
        } else {
          Text(g, text, bounds, color, bold, centered);
        }
      };

      const float p = Progress(GetTickCount64());
      if (p > 0) {
        const float width = 60 + (Width() - 60) * p;
        const float height = 22 + 16 * p;
        const RectF capsule((kCanvasWidth - width) / 2, 15 - 8 * (1 - p), width,
                            height);
        text_clip = capsule;
        Round(g, capsule, height / 2, palette_.surface, palette_.border);
        if (p < .85f) {
          Gdiplus::SolidBrush dot(palette_.accent);
          g.FillEllipse(&dot, 170.0f, capsule.Y + height / 2 - 2, 4.0f, 4.0f);
        } else {
          g.SetClip(capsule);
          const float x = capsule.X + 10;
          DrawLogo(g, capsule, x);
          if (replying_) {
            Round(g, {48, 20, 206, 28}, 14, palette_.entry, palette_.border);
            DrawButton(g, Action::send,
                       CanSend() ? palette_.accent : palette_.entry,
                       unicode_runs);
            DrawButton(g, Action::close, palette_.control, unicode_runs);
          } else {
            const float name_width = std::clamp(title_width_ + 6.0f, 22.0f,
                                                is_call_ ? 78.0f : 107.0f);
            const float name_x = x + 31;
            draw_text(title_, {name_x, capsule.Y, name_width, height},
                      palette_.text, true);
            const float body_x = name_x + name_width + 7;
            Gdiplus::SolidBrush separator(palette_.muted);
            g.FillEllipse(&separator, body_x - 5, capsule.Y + height / 2 - 1,
                          2.0f, 2.0f);
            draw_text(body_,
                      {body_x, capsule.Y,
                       std::max(0.0f, capsule.GetRight() - body_x - 82.0f),
                       height},
                      palette_.secondary);
            if (is_call_) {
              DrawButton(g, Action::accept, Color(24, 117, 59), unicode_runs);
              DrawButton(g, Action::decline, Color(183, 45, 57), unicode_runs);
            } else {
              DrawButton(g, Action::reply, palette_.control, unicode_runs);
              DrawButton(g, Action::open, palette_.control, unicode_runs);
            }
          }
          g.ResetClip();
        }
        if (reply_failed_) {
          Round(g, {52, 59, 240, 26}, 7, palette_.error_tint, palette_.border);
          draw_text(Wide(Field(notice_, "send_error")), {52, 59, 240, 26},
                    palette_.error_text, false, true);
        } else if (tooltip_) {
          if (const auto *key = TooltipKey()) {
            const auto button = Button(hovered_action_);
            const float x = std::clamp(button.X + button.Width / 2 - 60, 0.0f,
                                       kCanvasWidth - 120.0f);
            Round(g, {x, 59, 120, 26}, 7, palette_.surface, palette_.border);
            draw_text(Wide(Field(notice_, key)), {x, 59, 120, 26},
                      palette_.text, false, true);
          }
        }
      }
    }
    if (!unicode_runs.empty() &&
        !PaintUnicodeText(buffer, client, text_clip, unicode_runs)) {
      Graphics fallback(buffer);
      fallback.ScaleTransform(scale_, scale_);
      fallback.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
      for (const auto &run : unicode_runs) {
        if (run.icon)
          continue;
        Text(fallback, run.text, run.bounds, run.color, run.bold, run.centered);
      }
    }
    BitBlt(target, 0, 0, client.right, client.bottom, buffer, 0, 0, SRCCOPY);
    SelectObject(buffer, previous);
    DeleteObject(image);
    DeleteDC(buffer);
  }

  Action Hit(LPARAM value) const {
    const Gdiplus::PointF at(GET_X_LPARAM(value) / scale_,
                             GET_Y_LPARAM(value) / scale_);
    const auto actions =
        is_call_    ? std::vector<Action>{Action::accept, Action::decline}
        : replying_ ? std::vector<Action>{Action::send, Action::close}
                    : std::vector<Action>{Action::reply, Action::open};
    for (const auto action : actions) {
      if (Button(action).Contains(at))
        return action;
    }
    return Action::none;
  }

  void EndReply() {
    SetReplyTyping(false);
    pending_reply_.reset();
    sending_ = false;
    reply_failed_ = false;
    has_reply_text_ = false;
    const auto previous = std::exchange(previous_foreground_, nullptr);
    if (replying_ && GetForegroundWindow() == window_) {
      const auto target =
          previous && IsWindowVisible(previous) && !IsIconic(previous)
              ? previous
              : GetShellWindow();
      if (target)
        SetForegroundWindow(target);
    }
    if (edit_) {
      const auto edit = edit_;
      edit_ = nullptr;
      DestroyWindow(edit);
    }
    if (edit_font_) {
      DeleteObject(edit_font_);
      edit_font_ = nullptr;
    }
    if (edit_brush_) {
      DeleteObject(edit_brush_);
      edit_brush_ = nullptr;
    }
    for (const auto &path : registered_edit_fonts_) {
      RemoveFontResourceExW(path.c_str(), FR_PRIVATE, nullptr);
    }
    registered_edit_fonts_.clear();
    if (replying_) {
      SetWindowLongPtrW(window_, GWL_EXSTYLE,
                        GetWindowLongPtrW(window_, GWL_EXSTYLE) |
                            WS_EX_NOACTIVATE);
    }
    replying_ = false;
  }

  void BeginReply() {
    if (replying_)
      return;
    edit_ = CreateWindowExW(0, L"EDIT", nullptr,
                            WS_CHILD | WS_VISIBLE | ES_AUTOHSCROLL, Pixels(57),
                            Pixels(26), Pixels(188), Pixels(18), window_,
                            nullptr, GetModuleHandle(nullptr), nullptr);
    if (!edit_)
      return;
    previous_foreground_ = GetForegroundWindow();
    if (!edit_brush_)
      edit_brush_ = CreateSolidBrush(ToColorRef(palette_.entry));
    SetWindowSubclass(edit_, EditProc, 1, reinterpret_cast<DWORD_PTR>(this));
    replying_ = true;
    PrepareTextFormats();
    for (const auto &path : font_paths_) {
      if (AddFontResourceExW(path.c_str(), FR_PRIVATE, nullptr)) {
        registered_edit_fonts_.push_back(path);
      }
    }
    edit_font_ =
        CreateFontW(-Pixels(13), 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET,
                    0, 0, CLEARTYPE_QUALITY, 0, resolved_font_family_.c_str());
    SendMessageW(edit_, WM_SETFONT, reinterpret_cast<WPARAM>(edit_font_), TRUE);
    SendMessageW(edit_, EM_SETLIMITTEXT, 4096, 0);
    SendMessageW(
        edit_, EM_SETCUEBANNER, TRUE,
        reinterpret_cast<LPARAM>(Wide(Field(notice_, "reply_hint")).c_str()));
    SetWindowLongPtrW(window_, GWL_EXSTYLE,
                      GetWindowLongPtrW(window_, GWL_EXSTYLE) &
                          ~WS_EX_NOACTIVATE);
    SetForegroundWindow(window_);
    SetFocus(edit_);
    hovered_action_ = Action::none;
    tooltip_ = false;
    InvalidateRect(window_, nullptr, FALSE);
  }

  std::wstring ReplyText() const {
    const int length = GetWindowTextLengthW(edit_);
    std::wstring value(length + 1, L'\0');
    value.resize(GetWindowTextW(edit_, value.data(), length + 1));
    return value;
  }

  void SetReplyTyping(bool active, bool refresh = false) {
    if (reply_typing_ == active && !refresh)
      return;
    reply_typing_ = active;
    last_typing_event_ = GetTickCount64();
    channel_.InvokeMethod(
        "reply_typing",
        std::make_unique<Value>(Map{
            {Value("chat_id"), Value(Field(notice_, "chat_id"))},
            {Value("is_typing"), Value(active)},
        }));
  }

  void ReplyChanged() {
    if (!replying_ || sending_)
      return;
    has_reply_text_ =
        ReplyText().find_first_not_of(L" \t\r\n") != std::wstring::npos;
    reply_failed_ = false;
    last_edit_ = GetTickCount64();
    SetReplyTyping(has_reply_text_);
    InvalidateRect(window_, nullptr, FALSE);
  }

  void SendReply() {
    if (!edit_ || !CanSend())
      return;
    const auto text = Utf8(ReplyText());
    SetReplyTyping(false);
    sending_ = true;
    reply_failed_ = false;
    SendMessageW(edit_, EM_SETREADONLY, TRUE, 0);
    InvalidateRect(window_, nullptr, FALSE);
    pending_reply_ = std::make_shared<int>(0);
    const std::weak_ptr<int> request = pending_reply_;
    const auto finish = [this, request](bool ok) {
      if (request.expired())
        return;
      pending_reply_.reset();
      if (ok) {
        Close();
      } else {
        sending_ = false;
        reply_failed_ = true;
        SendMessageW(edit_, EM_SETREADONLY, FALSE, 0);
        InvalidateRect(window_, nullptr, FALSE);
      }
    };
    channel_.InvokeMethod(
        "reply_message",
        std::make_unique<Value>(Map{
            {Value("chat_id"), Value(Field(notice_, "chat_id"))},
            {Value("text"), Value(text)},
        }),
        std::make_unique<flutter::MethodResultFunctions<Value>>(
            [finish](const Value *result) {
              const auto *ok = result ? std::get_if<bool>(result) : nullptr;
              finish(ok && *ok);
            },
            [finish](const std::string &, const std::string &, const Value *) {
              finish(false);
            },
            [finish]() { finish(false); }));
  }

  static LRESULT CALLBACK EditProc(HWND window, UINT message, WPARAM w,
                                   LPARAM l, UINT_PTR id, DWORD_PTR data) {
    auto *self = reinterpret_cast<Impl *>(data);
    if (message == WM_KEYDOWN && (w == VK_RETURN || w == VK_ESCAPE)) {
      self->Activate(w == VK_RETURN ? Action::send : Action::close);
      return 0;
    }
    if (message == WM_NCDESTROY)
      RemoveWindowSubclass(window, EditProc, id);
    return DefSubclassProc(window, message, w, l);
  }

  void Activate(Action action) {
    const char *method = nullptr;
    switch (action) {
    case Action::reply:
      BeginReply();
      return;
    case Action::close:
      Close();
      return;
    case Action::open:
      method = "open_notification_chat";
      break;
    case Action::accept:
      method = "accept_call";
      break;
    case Action::decline:
      method = "decline_call";
      break;
    case Action::send:
      SendReply();
      return;
    default:
      return;
    }
    Map args{{Value("chat_id"), Value(Field(notice_, "chat_id"))},
             {Value("call_id"), Value(Field(notice_, "call_id"))}};
    Close();
    channel_.InvokeMethod(method, std::make_unique<Value>(std::move(args)));
  }

  static LRESULT CALLBACK Dispatch(HWND window, UINT message, WPARAM w,
                                   LPARAM l) {
    if (message == WM_NCCREATE) {
      auto *data = reinterpret_cast<CREATESTRUCT *>(l);
      SetWindowLongPtrW(window, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(data->lpCreateParams));
    }
    auto *self =
        reinterpret_cast<Impl *>(GetWindowLongPtrW(window, GWLP_USERDATA));
    return self ? self->Handle(window, message, w, l)
                : DefWindowProcW(window, message, w, l);
  }

  LRESULT Handle(HWND window, UINT message, WPARAM w, LPARAM l) {
    switch (message) {
    case WM_MOUSEACTIVATE:
      return replying_ ? MA_ACTIVATE : MA_NOACTIVATE;
    case WM_CLOSE:
      Close();
      return 0;
    case WM_ERASEBKGND:
      return 1;
    case WM_CTLCOLOREDIT:
    case WM_CTLCOLORSTATIC:
      if (edit_ && reinterpret_cast<HWND>(l) == edit_) {
        const auto dc = reinterpret_cast<HDC>(w);
        SetTextColor(dc, ToColorRef(palette_.text));
        SetBkColor(dc, ToColorRef(palette_.entry));
        return reinterpret_cast<LRESULT>(edit_brush_);
      }
      break;
    case WM_COMMAND:
      if (edit_ && reinterpret_cast<HWND>(l) == edit_ &&
          HIWORD(w) == EN_CHANGE) {
        ReplyChanged();
        return 0;
      }
      break;
    case WM_PAINT: {
      PAINTSTRUCT paint{};
      const auto dc = BeginPaint(window, &paint);
      if (window_)
        Paint(dc);
      EndPaint(window, &paint);
      return 0;
    }
    case WM_MOUSEMOVE: {
      if (phase_ != Phase::steady)
        return 0;
      if (!hover_) {
        TRACKMOUSEEVENT track{sizeof(TRACKMOUSEEVENT), TME_LEAVE, window, 0};
        TrackMouseEvent(&track);
        hover_ = true;
      }
      const auto action = Hit(l);
      if (action != hovered_action_) {
        hovered_action_ = action;
        hover_started_ = GetTickCount64();
        tooltip_ = false;
        InvalidateRect(window, nullptr, FALSE);
      }
      return 0;
    }
    case WM_MOUSELEAVE:
      // The narrow transparent gap between the rows can briefly receive a
      // leave.
      leave_at_ = GetTickCount64() + 160;
      return 0;
    case WM_LBUTTONUP:
      if (phase_ == Phase::steady)
        Activate(Hit(l));
      return 0;
    case WM_TIMER: {
      const auto now = GetTickCount64();
      if (phase_ == Phase::opening || phase_ == Phase::closing) {
        const ULONGLONG duration =
            animate_ ? (phase_ == Phase::opening ? 380 : 240) : 0;
        if (now - started_ >= duration) {
          if (phase_ == Phase::closing) {
            phase_ = Phase::hidden;
            KillTimer(window, kAnimationTimer);
            ShowWindow(window, SW_HIDE);
            return 0;
          }
          phase_ = Phase::steady;
          SetTimer(window, kAnimationTimer, kIdleInterval, nullptr);
        }
        const auto opacity =
            static_cast<BYTE>(std::min(1.0f, Progress(now) * 2) * 255);
        SetLayeredWindowAttributes(window, kTransparent, opacity,
                                   LWA_COLORKEY | LWA_ALPHA);
        InvalidateRect(window, nullptr, FALSE);
      }
      if (leave_at_ && now >= leave_at_) {
        leave_at_ = 0;
        POINT cursor{};
        GetCursorPos(&cursor);
        const auto target = WindowFromPoint(cursor);
        if (target != window && target != edit_) {
          hover_ = false;
          hovered_action_ = Action::none;
          tooltip_ = false;
          expires_ = now + 5000;
          InvalidateRect(window, nullptr, FALSE);
        } else {
          TRACKMOUSEEVENT track{sizeof(TRACKMOUSEEVENT), TME_LEAVE, window, 0};
          TrackMouseEvent(&track);
        }
      }
      if (hovered_action_ != Action::none && !tooltip_ &&
          now - hover_started_ >= 350) {
        tooltip_ = true;
        InvalidateRect(window, nullptr, FALSE);
      }
      if (reply_typing_) {
        if (now - last_edit_ >= 3000) {
          SetReplyTyping(false);
        } else if (now - last_typing_event_ >= 2000) {
          SetReplyTyping(true, true);
        }
      }
      if (!is_call_ && !hover_ && !replying_ && phase_ == Phase::steady &&
          now >= expires_) {
        Close();
      }
      return 0;
    }
    }
    return DefWindowProcW(window, message, w, l);
  }

  enum class Phase { hidden, opening, steady, closing };
  flutter::MethodChannel<Value> channel_;
  HWND window_ = nullptr;
  HWND edit_ = nullptr;
  HFONT edit_font_ = nullptr;
  HBRUSH edit_brush_ = nullptr;
  ULONG_PTR graphics_ = 0;
  std::unique_ptr<Gdiplus::Bitmap> logo_;
  std::wstring font_family_ = L"Segoe UI";
  std::wstring resolved_font_family_ = L"Segoe UI";
  std::vector<std::wstring> font_paths_;
  std::vector<std::wstring> registered_edit_fonts_;
  ComPtr<IDWriteFactory> font_factory_;
  ComPtr<IDWriteFontCollection> font_collection_;
  ComPtr<IDWriteTextFormat> icon_format_;
  bool icon_font_attempted_ = false;
  float title_width_ = 0;
  ComPtr<ID2D1DCRenderTarget> text_target_;
  ComPtr<IDWriteTextFormat> text_formats_[2];
  Map notice_;
  Palette palette_;
  std::wstring title_;
  std::wstring body_;
  Phase phase_ = Phase::hidden;
  Action hovered_action_ = Action::none;
  float scale_ = 1;
  bool is_call_ = false;
  bool animate_ = true;
  bool hover_ = false;
  bool replying_ = false;
  HWND previous_foreground_ = nullptr;
  bool has_reply_text_ = false;
  bool reply_typing_ = false;
  bool sending_ = false;
  bool reply_failed_ = false;
  std::shared_ptr<int> pending_reply_;
  bool tooltip_ = false;
  ULONGLONG started_ = 0;
  ULONGLONG expires_ = 0;
  ULONGLONG leave_at_ = 0;
  ULONGLONG hover_started_ = 0;
  ULONGLONG last_edit_ = 0;
  ULONGLONG last_typing_event_ = 0;
};

NotificationPopup::NotificationPopup(flutter::BinaryMessenger *messenger)
    : impl_(std::make_unique<Impl>(messenger)) {}
NotificationPopup::~NotificationPopup() = default;
