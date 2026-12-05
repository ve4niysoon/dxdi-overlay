unit DxgiDraw;

interface

uses
  Winapi.Windows,
  Winapi.DXGI,
  Winapi.DXGI1_2,
  Winapi.DxgiFormat,
  Winapi.DxgiType,
  Winapi.D3D11,
  Winapi.D3DCommon,
  Winapi.D2D1,
  System.SysUtils,
  System.Math,
  DCompApi;

type
  TD3DColor = Cardinal;

  TDrawInfo = record
    Width: Integer;
    Height: Integer;
    Left: Integer;
    Top: Integer;
  end;

  TDxgiDraw = class
  private
    FTargetHwnd: HWND;
    FWidth: Integer;
    FHeight: Integer;
    FLeft: Integer;
    FTop: Integer;

    FD3DDevice: ID3D11Device;
    FD3DContext: ID3D11DeviceContext;
    FDXGIDevice: IDXGIDevice;
    FDXGIFactory: IDXGIFactory2;
    FSwapChain: IDXGISwapChain1;

    FDCompDevice: IDCompositionDevice;
    FDCompTarget: IDCompositionTarget;
    FDCompVisual: IDCompositionVisual;

    FD2DFactory: ID2D1Factory;
    FDWriteFactory: IDWriteFactory;
    FRenderTarget: ID2D1RenderTarget;
    FBrush: ID2D1SolidColorBrush;
    FDefaultTextFormat: IDWriteTextFormat;
    FFontName: string;
    FFontSize: Single;

    FInitialized: Boolean;
    FInFrame: Boolean;
    FLastError: string;

    procedure ReleaseSwapChainResources;
    function CreateSwapChainAndTarget: Boolean;
    function RecreateRenderTarget: Boolean;
    function EnsureBrush(Color: TD3DColor): Boolean;
    function EnsureTextFormat(const FontName: string; FontSize: Single;
      out TextFormat: IDWriteTextFormat): Boolean;
  public
    constructor Create;
    destructor Destroy; override;

    function Initialize(TargetHwnd: HWND; Width, Height: Integer;
      Left: Integer = 0; Top: Integer = 0): Boolean;
    procedure Resize(Width, Height: Integer; Left: Integer = 0; Top: Integer = 0);

    function BeginScene: Boolean;
    procedure EndScene(SyncInterval: UINT = 1);

    procedure Line(X1, Y1, X2, Y2: Single; Color: TD3DColor; Thickness: Single = 1.0);
    procedure Box(X, Y, W, H, Thickness: Single; Color: TD3DColor);
    procedure FillRGB(X, Y, W, H: Single; Color: TD3DColor);
    procedure Circle(CX, CY, Radius: Single; Color: TD3DColor;
      Thickness: Single = 1.0; Filled: Boolean = False);
    procedure Text(X, Y: Single; const Msg: string; Color: TD3DColor); overload;
    procedure Text(X, Y: Single; const Msg: string; Color: TD3DColor;
      FontSize: Single; const FontName: string = 'Consolas'); overload;
    procedure DrawBitmapFromBuffer(X, Y: Single; W, H: Integer;
      Format: DXGI_FORMAT; const Buffer: Pointer; Pitch: Integer = 0;
      Opacity: Single = 1.0);

    procedure SetDefaultFont(const FontName: string; FontSize: Single);

    property Initialized: Boolean read FInitialized;
    property LastError: string read FLastError;
    property Width: Integer read FWidth;
    property Height: Integer read FHeight;
    property D3DDevice: ID3D11Device read FD3DDevice;
    property D3DContext: ID3D11DeviceContext read FD3DContext;
    property DXGIDevice: IDXGIDevice read FDXGIDevice;
  end;

function D3DCOLOR_RGBA(R, G, B, A: Byte): TD3DColor; inline;
function D3DCOLOR_ARGB(A, R, G, B: Byte): TD3DColor; inline;
function D3DColorToColorF(Color: TD3DColor): D2D1_COLOR_F; inline;

implementation

function D3DCOLOR_RGBA(R, G, B, A: Byte): TD3DColor;
begin
  Result := (Cardinal(A) shl 24) or (Cardinal(R) shl 16) or (Cardinal(G) shl 8) or Cardinal(B);
end;

function D3DCOLOR_ARGB(A, R, G, B: Byte): TD3DColor;
begin
  Result := (Cardinal(A) shl 24) or (Cardinal(R) shl 16) or (Cardinal(G) shl 8) or Cardinal(B);
end;

function D3DColorToColorF(Color: TD3DColor): D2D1_COLOR_F;
begin
  Result.a := ((Color shr 24) and $FF) / 255.0;
  Result.r := ((Color shr 16) and $FF) / 255.0;
  Result.g := ((Color shr 8) and $FF) / 255.0;
  Result.b := (Color and $FF) / 255.0;
end;

function Pt2F(X, Y: Single): D2D1_POINT_2F; inline;
begin
  Result.x := X;
  Result.y := Y;
end;

function RectF(L, T, R, B: Single): D2D1_RECT_F; inline;
begin
  Result.left := L;
  Result.top := T;
  Result.right := R;
  Result.bottom := B;
end;

function EllipseF(CX, CY, RX, RY: Single): D2D1_ELLIPSE; inline;
begin
  Result.point.x := CX;
  Result.point.y := CY;
  Result.radiusX := RX;
  Result.radiusY := RY;
end;

{ TDxgiDraw }

constructor TDxgiDraw.Create;
begin
  inherited Create;
  FFontName := 'Consolas';
  FFontSize := 13.0;
end;

destructor TDxgiDraw.Destroy;
begin
  ReleaseSwapChainResources;
  FDefaultTextFormat := nil;
  FBrush := nil;
  FDCompVisual := nil;
  FDCompTarget := nil;
  FDCompDevice := nil;
  FDWriteFactory := nil;
  FD2DFactory := nil;
  FDXGIFactory := nil;
  FDXGIDevice := nil;
  FD3DContext := nil;
  FD3DDevice := nil;
  inherited Destroy;
end;

procedure TDxgiDraw.ReleaseSwapChainResources;
begin
  FBrush := nil;
  FRenderTarget := nil;
  if FDCompVisual <> nil then
    FDCompVisual.SetContent(nil);
  if FDCompDevice <> nil then
    FDCompDevice.Commit;
  FSwapChain := nil;
end;

function TDxgiDraw.Initialize(TargetHwnd: HWND; Width, Height: Integer;
  Left, Top: Integer): Boolean;
const
  FeatureLevels: array[0..3] of D3D_FEATURE_LEVEL = (
    D3D_FEATURE_LEVEL_11_1,
    D3D_FEATURE_LEVEL_11_0,
    D3D_FEATURE_LEVEL_10_1,
    D3D_FEATURE_LEVEL_10_0
  );
var
  hr: HRESULT;
  Flags: UINT;
  ActualLevel: D3D_FEATURE_LEVEL;
  DXGIAdapter: IDXGIAdapter;
  FactoryUnk: IUnknown;
begin
  Result := False;
  FInitialized := False;
  FLastError := '';

  FTargetHwnd := TargetHwnd;
  FWidth := Max(1, Width);
  FHeight := Max(1, Height);
  FLeft := Left;
  FTop := Top;

  Flags := D3D11_CREATE_DEVICE_BGRA_SUPPORT;
  hr := D3D11CreateDevice(
    nil,
    D3D_DRIVER_TYPE_HARDWARE,
    0,
    Flags,
    @FeatureLevels[0],
    Length(FeatureLevels),
    D3D11_SDK_VERSION,
    FD3DDevice,
    ActualLevel,
    FD3DContext
  );

  if Failed(hr) then
  begin
    hr := D3D11CreateDevice(
      nil,
      D3D_DRIVER_TYPE_WARP,
      0,
      Flags,
      @FeatureLevels[0],
      Length(FeatureLevels),
      D3D11_SDK_VERSION,
      FD3DDevice,
      ActualLevel,
      FD3DContext
    );
  end;

  if Failed(hr) then
  begin
    FLastError := Format('D3D11CreateDevice failed: 0x%.8x', [hr]);
    Exit;
  end;

  if not Supports(FD3DDevice, IDXGIDevice, FDXGIDevice) then
  begin
    FLastError := 'Failed to query IDXGIDevice';
    Exit;
  end;

  hr := FDXGIDevice.GetAdapter(DXGIAdapter);
  if Failed(hr) then
  begin
    FLastError := Format('IDXGIDevice.GetAdapter failed: 0x%.8x', [hr]);
    Exit;
  end;

  hr := DXGIAdapter.GetParent(IDXGIFactory2, FactoryUnk);
  if Failed(hr) or not Supports(FactoryUnk, IDXGIFactory2, FDXGIFactory) then
  begin
    FLastError := Format('GetParent(IDXGIFactory2) failed: 0x%.8x', [hr]);
    Exit;
  end;

  hr := D2D1CreateFactory(
    D2D1_FACTORY_TYPE_SINGLE_THREADED,
    IID_ID2D1Factory,
    nil,
    FD2DFactory
  );
  if Failed(hr) then
  begin
    FLastError := Format('D2D1CreateFactory failed: 0x%.8x', [hr]);
    Exit;
  end;

  hr := DWriteCreateFactory(
    DWRITE_FACTORY_TYPE_SHARED,
    IID_IDWriteFactory,
    IUnknown(FDWriteFactory)
  );
  if Failed(hr) then
  begin
    FLastError := Format('DWriteCreateFactory failed: 0x%.8x', [hr]);
    Exit;
  end;

  hr := DCompositionCreateDevice(FDXGIDevice, IDCompositionDevice, FDCompDevice);
  if Failed(hr) then
  begin
    FLastError := Format('DCompositionCreateDevice failed: 0x%.8x', [hr]);
    Exit;
  end;

  hr := FDCompDevice.CreateTargetForHwnd(FTargetHwnd, True, FDCompTarget);
  if Failed(hr) then
  begin
    FLastError := Format('CreateTargetForHwnd failed: 0x%.8x', [hr]);
    Exit;
  end;

  hr := FDCompDevice.CreateVisual(FDCompVisual);
  if Failed(hr) then
  begin
    FLastError := Format('CreateVisual failed: 0x%.8x', [hr]);
    Exit;
  end;

  hr := FDCompTarget.SetRoot(FDCompVisual);
  if Failed(hr) then
  begin
    FLastError := Format('SetRoot failed: 0x%.8x', [hr]);
    Exit;
  end;

  if not CreateSwapChainAndTarget then
    Exit;

  FInitialized := True;
  Result := True;
end;

function TDxgiDraw.CreateSwapChainAndTarget: Boolean;
var
  Desc: DXGI_SWAP_CHAIN_DESC1;
  hr: HRESULT;
begin
  Result := False;
  FillChar(Desc, SizeOf(Desc), 0);
  Desc.Width := Max(1, FWidth);
  Desc.Height := Max(1, FHeight);
  Desc.Format := DXGI_FORMAT_B8G8R8A8_UNORM;
  Desc.Stereo := False;
  Desc.SampleDesc.Count := 1;
  Desc.SampleDesc.Quality := 0;
  Desc.BufferUsage := DXGI_USAGE_RENDER_TARGET_OUTPUT;
  Desc.BufferCount := 2;
  Desc.Scaling := DXGI_SCALING_STRETCH;
  Desc.SwapEffect := DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL;
  Desc.AlphaMode := DXGI_ALPHA_MODE_PREMULTIPLIED;
  Desc.Flags := 0;

  hr := FDXGIFactory.CreateSwapChainForComposition(
    FD3DDevice,
    @Desc,
    nil,
    FSwapChain
  );
  if Failed(hr) then
  begin
    FLastError := Format('CreateSwapChainForComposition failed: 0x%.8x', [hr]);
    Exit;
  end;

  hr := FDCompVisual.SetContent(FSwapChain);
  if Failed(hr) then
  begin
    FLastError := Format('SetContent failed: 0x%.8x', [hr]);
    Exit;
  end;

  hr := FDCompDevice.Commit;
  if Failed(hr) then
  begin
    FLastError := Format('DCompDevice.Commit failed: 0x%.8x', [hr]);
    Exit;
  end;

  Result := RecreateRenderTarget;
end;

function TDxgiDraw.RecreateRenderTarget: Boolean;
var
  hr: HRESULT;
  Surface: IDXGISurface;
  Props: D2D1_RENDER_TARGET_PROPERTIES;
begin
  Result := False;
  FBrush := nil;
  FRenderTarget := nil;

  if FSwapChain = nil then
    Exit;

  hr := FSwapChain.GetBuffer(0, IDXGISurface, Surface);
  if Failed(hr) then
  begin
    FLastError := Format('SwapChain.GetBuffer(IDXGISurface) failed: 0x%.8x', [hr]);
    Exit;
  end;

  FillChar(Props, SizeOf(Props), 0);
  Props.&type := D2D1_RENDER_TARGET_TYPE_DEFAULT;
  Props.pixelFormat.format := DXGI_FORMAT_B8G8R8A8_UNORM;
  Props.pixelFormat.alphaMode := D2D1_ALPHA_MODE_PREMULTIPLIED;
  Props.dpiX := 96.0;
  Props.dpiY := 96.0;
  Props.usage := D2D1_RENDER_TARGET_USAGE_NONE;
  Props.minLevel := D2D1_FEATURE_LEVEL_DEFAULT;

  hr := FD2DFactory.CreateDxgiSurfaceRenderTarget(Surface, Props, FRenderTarget);
  if Failed(hr) then
  begin
    FLastError := Format('CreateDxgiSurfaceRenderTarget failed: 0x%.8x', [hr]);
    Exit;
  end;

  Result := True;
end;

procedure TDxgiDraw.Resize(Width, Height: Integer; Left, Top: Integer);
var
  hr: HRESULT;
begin
  if not FInitialized then
    Exit;

  FWidth := Max(1, Width);
  FHeight := Max(1, Height);
  FLeft := Left;
  FTop := Top;

  FBrush := nil;
  FRenderTarget := nil;
  if FSwapChain <> nil then
  begin
    hr := FSwapChain.ResizeBuffers(0, FWidth, FHeight, DXGI_FORMAT_UNKNOWN, 0);
    if Succeeded(hr) then
      RecreateRenderTarget;
  end;
end;

function TDxgiDraw.BeginScene: Boolean;
var
  ClearColor: D2D1_COLOR_F;
begin
  Result := False;
  if not FInitialized then
    Exit;

  if FRenderTarget = nil then
  begin
    if not RecreateRenderTarget then
      Exit;
  end;

  FRenderTarget.BeginDraw;
  ClearColor.r := 0;
  ClearColor.g := 0;
  ClearColor.b := 0;
  ClearColor.a := 0;
  FRenderTarget.Clear(ClearColor);
  FInFrame := True;
  Result := True;
end;

procedure TDxgiDraw.EndScene(SyncInterval: UINT);
var
  hr: HRESULT;
begin
  if not FInFrame then
    Exit;

  FInFrame := False;
  hr := FRenderTarget.EndDraw;
  if hr = D2DERR_RECREATE_TARGET then
  begin
    RecreateRenderTarget;
    Exit;
  end;

  if FSwapChain <> nil then
    FSwapChain.Present(SyncInterval, 0);
end;

function TDxgiDraw.EnsureBrush(Color: TD3DColor): Boolean;
var
  hr: HRESULT;
  ColF: D2D1_COLOR_F;
begin
  Result := False;
  if FRenderTarget = nil then
    Exit;

  ColF := D3DColorToColorF(Color);
  if FBrush = nil then
  begin
    hr := FRenderTarget.CreateSolidColorBrush(ColF, nil, FBrush);
    Result := Succeeded(hr) and (FBrush <> nil);
  end
  else
  begin
    FBrush.SetColor(ColF);
    Result := True;
  end;
end;

function TDxgiDraw.EnsureTextFormat(const FontName: string; FontSize: Single;
  out TextFormat: IDWriteTextFormat): Boolean;
var
  hr: HRESULT;
begin
  Result := False;
  if FDWriteFactory = nil then
    Exit;

  if (FontName = FFontName) and (Abs(FontSize - FFontSize) < 0.01) and (FDefaultTextFormat <> nil) then
  begin
    TextFormat := FDefaultTextFormat;
    Exit(True);
  end;

  hr := FDWriteFactory.CreateTextFormat(
    PWideChar(FontName),
    nil,
    DWRITE_FONT_WEIGHT_BOLD,
    DWRITE_FONT_STYLE_NORMAL,
    DWRITE_FONT_STRETCH_NORMAL,
    Max(6.0, FontSize),
    'ru-RU',
    TextFormat
  );
  Result := Succeeded(hr) and (TextFormat <> nil);
end;

procedure TDxgiDraw.SetDefaultFont(const FontName: string; FontSize: Single);
begin
  FFontName := FontName;
  FFontSize := Max(6.0, FontSize);
  FDefaultTextFormat := nil;
  if FDWriteFactory <> nil then
  begin
    FDWriteFactory.CreateTextFormat(
      PWideChar(FFontName),
      nil,
      DWRITE_FONT_WEIGHT_BOLD,
      DWRITE_FONT_STYLE_NORMAL,
      DWRITE_FONT_STRETCH_NORMAL,
      FFontSize,
      'ru-RU',
      FDefaultTextFormat
    );
  end;
end;

procedure TDxgiDraw.Line(X1, Y1, X2, Y2: Single; Color: TD3DColor; Thickness: Single);
begin
  if (not FInFrame) or (not EnsureBrush(Color)) then
    Exit;
  FRenderTarget.DrawLine(Pt2F(X1, Y1), Pt2F(X2, Y2), FBrush, Max(0.5, Thickness), nil);
end;

procedure TDxgiDraw.Box(X, Y, W, H, Thickness: Single; Color: TD3DColor);
begin
  if (not FInFrame) or (not EnsureBrush(Color)) then
    Exit;
  FRenderTarget.DrawRectangle(RectF(X, Y, X + W, Y + H), FBrush, Max(0.5, Thickness), nil);
end;

procedure TDxgiDraw.FillRGB(X, Y, W, H: Single; Color: TD3DColor);
begin
  if (not FInFrame) or (not EnsureBrush(Color)) then
    Exit;
  FRenderTarget.FillRectangle(RectF(X, Y, X + W, Y + H), FBrush);
end;

procedure TDxgiDraw.Circle(CX, CY, Radius: Single; Color: TD3DColor;
  Thickness: Single; Filled: Boolean);
begin
  if (not FInFrame) or (Radius <= 0.2) or (not EnsureBrush(Color)) then
    Exit;

  if Filled then
    FRenderTarget.FillEllipse(EllipseF(CX, CY, Radius, Radius), FBrush)
  else
    FRenderTarget.DrawEllipse(EllipseF(CX, CY, Radius, Radius), FBrush, Max(0.5, Thickness), nil);
end;

procedure TDxgiDraw.Text(X, Y: Single; const Msg: string; Color: TD3DColor);
begin
  Text(X, Y, Msg, Color, FFontSize, FFontName);
end;

procedure TDxgiDraw.Text(X, Y: Single; const Msg: string; Color: TD3DColor;
  FontSize: Single; const FontName: string);
var
  TF: IDWriteTextFormat;
begin
  if (not FInFrame) or (Msg = '') or (not EnsureBrush(Color)) then
    Exit;

  if EnsureTextFormat(FontName, FontSize, TF) then
  begin
    FRenderTarget.DrawText(
      PWideChar(Msg),
      Length(Msg),
      TF,
      RectF(X, Y, FWidth, FHeight),
      FBrush,
      D2D1_DRAW_TEXT_OPTIONS_NONE,
      DWRITE_MEASURING_MODE_NATURAL
    );
  end;
end;

procedure TDxgiDraw.DrawBitmapFromBuffer(X, Y: Single; W, H: Integer;
  Format: DXGI_FORMAT; const Buffer: Pointer; Pitch: Integer; Opacity: Single);
var
  BmpProps: TD2D1BitmapProperties;
  SizeU: D2D1_SIZE_U;
  Bmp: ID2D1Bitmap;
  DstRect: D2D1_RECT_F;
  hr: HRESULT;
  RowPitch: Cardinal;
  Bpp: Cardinal;
begin
  if (not FInFrame) or (FRenderTarget = nil) or (Buffer = nil) or (W <= 0) or (H <= 0) then
    Exit;

  case Format of
    DXGI_FORMAT_R16G16B16A16_FLOAT: Bpp := 8;
    DXGI_FORMAT_R32G32B32A32_FLOAT: Bpp := 16;
  else
    Bpp := 4; // B8G8R8A8_UNORM, R8G8B8A8_UNORM и т.п.
  end;

  if Pitch <= 0 then
    RowPitch := Cardinal(W) * Bpp
  else
    RowPitch := Cardinal(Pitch);

  FillChar(BmpProps, SizeOf(BmpProps), 0);
  BmpProps.pixelFormat.format := Format;
  BmpProps.pixelFormat.alphaMode := D2D1_ALPHA_MODE_PREMULTIPLIED;
  BmpProps.dpiX := 96.0;
  BmpProps.dpiY := 96.0;

  SizeU.width := Cardinal(W);
  SizeU.height := Cardinal(H);

  hr := FRenderTarget.CreateBitmap(SizeU, Buffer, RowPitch, BmpProps, Bmp);
  if Succeeded(hr) and (Bmp <> nil) then
  begin
    DstRect := RectF(X, Y, X + W, Y + H);
    FRenderTarget.DrawBitmap(Bmp, @DstRect, Opacity, D2D1_BITMAP_INTERPOLATION_MODE_LINEAR, nil);
  end;
end;

end.
