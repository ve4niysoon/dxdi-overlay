# DXGI Screen Overlay (Delphi x86 / x64)

Набор модулей для создания аппаратно-ускоренного сквозного и прозрачного оверлея поверх игр и любых других окон через **DXGI + Direct3D 11 + Direct2D / DirectWrite + DirectComposition**.

---

## Модули для подключения в свои проекты

Достаточно скопировать в проект 4 файла из `dxdi-main/`:
1. **`DCompApi.pas`** — биндинги `dcomp.dll` (DirectComposition).
2. **`DxgiDraw.pas`** — движок рисования (`TDxgiDraw`), цвет `D3DCOLOR_RGBA(R, G, B, A)` и примитивы.
3. **`DxgiFrame.pas`** — захват области экрана (`Frame.Get`) через DXGI Desktop Duplication (с автоматическим fallback на GDI) и вывод буфера на экран (`Frame.Put`).
4. **`DxgiScreenOverlay.pas`** — сквозное окно-оверлей `TDxgiScreenOverlay` и глобальные объекты `Overlay`, `Draw`, `Frame`, `Info`.

---

## Быстрый старт

```pascal
uses
  Winapi.Windows,
  DCompApi,
  DxgiDraw,
  DxgiScreenOverlay;

procedure Render_Debug;
const
  FontSpacing = 10;
begin
  Draw.Text(Info.Width - 110, 20 + (FontSpacing * 1), '===============', D3DCOLOR_RGBA($7F, $7F, $7F, $FF));
  Draw.Text(Info.Width - 110, 20 + (FontSpacing * 2), 'Debug:', D3DCOLOR_RGBA($FF, $FF, $FF, $FF));
  Draw.Text(Info.Width - 110, 20 + (FontSpacing * 3), '===============', D3DCOLOR_RGBA($7F, $7F, $7F, $FF));

  Draw.FillRGB(Info.Width - 110, 20 + (FontSpacing * 5), 50, 10, D3DCOLOR_RGBA($7F, $00, $00, $FF));
  Draw.Box(Info.Width - 60, 20 + (FontSpacing * 5), 50, 10, 1, D3DCOLOR_RGBA($00, $00, $FF, $FF));

  Draw.Line(Info.Width - 110, 20 + (FontSpacing * 7), Info.Width - 10, 20 + (FontSpacing * 7), D3DCOLOR_RGBA($00, $00, $FF, $FF));
  Draw.Circle(Info.Width - 60, 20 + (FontSpacing * 7) + 50, 40, D3DCOLOR_RGBA($00, $00, $FF, $FF));
  Draw.Text(Info.Width - 110, 20 + (FontSpacing * 8) + 80, '===============', D3DCOLOR_RGBA($7F, $7F, $7F, $FF));
end;
```

Инициализация и цикл отрисовки (в консольном или VCL/таймерном приложении):

```pascal
SetProcessDPIAware;

// '' — поверх всего экрана; можно передать точный заголовок окна, например 'Counter-Strike 2'
if not Overlay.Start('') then
  raise Exception.Create(Overlay.Draw.LastError);

Overlay.Draw.SetDefaultFont('Consolas', 12);
Overlay.OnRenderProc := Render_Debug;

Overlay.RenderFrame;
```

---

## Справочник API (`DxgiDraw` и `DxgiScreenOverlay`)

### Глобальные объекты (`DxgiScreenOverlay.pas`)
- `Overlay: TDxgiScreenOverlay` — управление окном-оверлеем:
  - `Overlay.Start(TargetWindowTitle: string = ''): Boolean` — создаёт сквозное окно и инициализирует DXGI. Если передан заголовок окна, оверлей автоматически подстраивается под его клиентскую область.
  - `Overlay.Stop` — закрывает оверлей.
  - `Overlay.RenderFrame` — обновляет границы, очищает кадр прозрачностью, вызывает `OnRenderProc` / `OnRenderMethod` и делает `SwapChain.Present`.
  - `Overlay.OnRenderProc` (`procedure`) или `Overlay.OnRenderMethod` (`procedure of object`) — ваш обработчик отрисовки кадра.
- `Draw: TDxgiDraw` — текущий экземпляр рисовальщика.
- `Info: TDrawInfo` — размеры и позиция области (`Info.Width`, `Info.Height`, `Info.Left`, `Info.Top`).

### Методы `Draw` (`DxgiDraw.pas`)
- `D3DCOLOR_RGBA(R, G, B, A: Byte): TD3DColor` — упаковка цвета (0..255).
- `Draw.SetDefaultFont(FontName: string; FontSize: Single)` — задаёт шрифт по умолчанию.
- `Draw.Text(X, Y: Single; const Msg: string; Color: TD3DColor)` — вывод текста шрифтом по умолчанию.
- `Draw.Text(X, Y: Single; const Msg: string; Color: TD3DColor; FontSize: Single; const FontName: string)` — вывод текста с указанным размером/шрифтом.
- `Draw.Line(X1, Y1, X2, Y2: Single; Color: TD3DColor; Thickness: Single = 1.0)` — линия.
- `Draw.Box(X, Y, W, H, Thickness: Single; Color: TD3DColor)` — контур прямоугольника.
- `Draw.FillRGB(X, Y, W, H: Single; Color: TD3DColor)` — залитый прямоугольник.
- `Draw.Circle(CX, CY, Radius: Single; Color: TD3DColor; Thickness: Single = 1.0; Filled: Boolean = False)` — окружность или заполненный круг.

### Захват и вывод области экрана (`DxgiFrame.pas`)
Глобальный объект `Frame: TDxgiFrame` (подключается автоматически с `DxgiScreenOverlay`):
- `Frame.Get(X, Y, W, H, DXGI_FORMAT_B8G8R8A8_UNORM, Buffer): Boolean` — захватывает прямоугольник `(X, Y, W, H)` с экрана в `Buffer: TBytes`.
- `Buffer := Frame.Get(X, Y, W, H, DXGI_FORMAT_B8G8R8A8_UNORM)` — функция-перегрузка, возвращающая `TBytes`.
- `Frame.Put(X, Y, W, H, DXGI_FORMAT_B8G8R8A8_UNORM, Buffer, Opacity = 1.0)` — выводит буфер/картинку на оверлей в позицию `(X, Y)` размером `(W, H)`.

Пример (картинка-в-картинке / лупа вокруг курсора):
```pascal
var
  Cur: TPoint;
  Buf: TBytes;
begin
  GetCursorPos(Cur);
  // Захватить область 100x100 вокруг курсора
  if Frame.Get(Cur.X - 50, Cur.Y - 50, 100, 100, DXGI_FORMAT_B8G8R8A8_UNORM, Buf) then
    // Вывести её в правый верхний угол
    Frame.Put(Info.Width - 110, 200, 100, 100, DXGI_FORMAT_B8G8R8A8_UNORM, Buf);
end;
```

### Примечание для игр
- Оверлей работает поверх оконного и безрамочного режимов игр.
- При запуске в **Exclusive Fullscreen** (монопольный полноэкранный режим DirectX) DWM не композитит сторонние окна — для игр используйте Borderless/Windowed режим.

---

- Ve4niySooN
- Обратная связь: https://exws.info (ve4niysoon@exws.info)