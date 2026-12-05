unit DxgiOverlay;

interface

uses
  Winapi.Windows,
  Winapi.Messages,
  Winapi.ActiveX,
  Winapi.DXGI,
  Winapi.DXGI1_2,
  Winapi.DxgiFormat,
  Winapi.DxgiType,
  Winapi.D3D11,
  Winapi.D3DCommon,
  Winapi.D2D1,
  System.SysUtils,
  System.Classes,
  System.UITypes,
  System.Generics.Collections,
  DCompApi;

type
  TOverlayShapeKind = (
    oskLine,
    oskRect,
    oskCircle,
    oskText
  );

  TCustomRenderCallback = procedure(Draw: TObject; Width, Height: Integer) of object;

  TOverlayShape = record
    Kind: TOverlayShapeKind;
    X1, Y1, X2, Y2: Single; // Для круга: X1,Y1 = центр, X2 = радиус (или bbox)
    Color: D2D1_COLOR_F;
    StrokeWidth: Single;
    Filled: Boolean;
    Text: string;
    FontSize: Single;
  end;

  TDxgiOverlayEngine = class
  private
    FTargetHwnd: HWND;
    FWidth: Integer;
    FHeight: Integer;
    FDpiX: Single;
    FDpiY: Single;

    // Direct3D / DXGI
    FD3DDevice: ID3D11Device;
    FD3DContext: ID3D11DeviceContext;
    FDXGIDevice: IDXGIDevice;
    FDXGIFactory: IDXGIFactory2;
    FSwapChain: IDXGISwapChain1;

    // DirectComposition
    FDCompDevice: IDCompositionDevice;
    FDCompTarget: IDCompositionTarget;
    FDCompVisual: IDCompositionVisual;

    // Direct2D / DirectWrite
    FD2DFactory: ID2D1Factory;
    FDWriteFactory: IDWriteFactory;
    FRenderTarget: ID2D1RenderTarget;

    FShapes: TList<TOverlayShape>;
    FPreviewShape: TOverlayShape;
    FHasPreview: Boolean;
    FInitialized: Boolean;
    FLastError: string;
    FOnCustomRender: TProc;

    procedure ReleaseSwapChainResources;
    function CreateSwapChainAndTarget: Boolean;
    function RecreateRenderTarget: Boolean;
    procedure DrawShapeItem(const Item: TOverlayShape);
  public
    constructor Create;
    destructor Destroy; override;

    function Initialize(TargetHwnd: HWND; Width, Height: Integer): Boolean;
    procedure Resize(Width, Height: Integer);
    procedure Render;

    procedure AddShape(const Shape: TOverlayShape);
    procedure SetPreview(const Shape: TOverlayShape);
    procedure ClearPreview;
    procedure UndoLast;
    procedure ClearAll;
    function ShapeCount: Integer;

    class function MakeColorF(AColor: TAlphaColor): D2D1_COLOR_F; static;
    class function RGBAColor(R, G, B: Byte; A: Byte = 255): D2D1_COLOR_F; static;

    property Initialized: Boolean read FInitialized;
    property LastError: string read FLastError;
    property Width: Integer read FWidth;
    property Height: Integer read FHeight;
    property RenderTarget: ID2D1RenderTarget read FRenderTarget;
    property WriteFactory: IDWriteFactory read FDWriteFactory;
    property OnCustomRender: TProc read FOnCustomRender write FOnCustomRender;
  end;

implementation

uses
  System.Math;

function D2D1Point2F(X, Y: Single): D2D1_POINT_2F; inline;
begin
  Result.x := X;
  Result.y := Y;
end;

function D2D1RectF(Left, Top, Right, Bottom: Single): D2D1_RECT_F; inline;
begin
  Result.left := Left;
  Result.top := Top;
  Result.right := Right;
  Result.bottom := Bottom;
end;

function D2D1Ellipse(CenterX, CenterY, RadiusX, RadiusY: Single): D2D1_ELLIPSE; inline;
begin
  Result.point.x := CenterX;
  Result.point.y := CenterY;
  Result.radiusX := RadiusX;
  Result.radiusY := RadiusY;
end;

{ TDxgiOverlayEngine }

constructor TDxgiOverlayEngine.Create;
begin
  inherited Create;
  FShapes := TList<TOverlayShape>.Create;
  FDpiX := 96.0;
  FDpiY := 96.0;
end;

destructor TDxgiOverlayEngine.Destroy;
begin
  ReleaseSwapChainResources;
  FDCompVisual := nil;
  FDCompTarget := nil;
  FDCompDevice := nil;
  FDWriteFactory := nil;
  FD2DFactory := nil;
  FDXGIFactory := nil;
  FDXGIDevice := nil;
  FD3DContext := nil;
  FD3DDevice := nil;
  FShapes.Free;
  inherited Destroy;
end;

class function TDxgiOverlayEngine.MakeColorF(AColor: TAlphaColor): D2D1_COLOR_F;
begin
  Result.a := TAlphaColorRec(AColor).A / 255.0;
  Result.r := TAlphaColorRec(AColor).R / 255.0;
  Result.g := TAlphaColorRec(AColor).G / 255.0;
  Result.b := TAlphaColorRec(AColor).B / 255.0;
end;

class function TDxgiOverlayEngine.RGBAColor(R, G, B, A: Byte): D2D1_COLOR_F;
begin
  Result.r := R / 255.0;
  Result.g := G / 255.0;
  Result.b := B / 255.0;
  Result.a := A / 255.0;
end;

procedure TDxgiOverlayEngine.ReleaseSwapChainResources;
begin
  FRenderTarget := nil;
  if FDCompVisual <> nil then
    FDCompVisual.SetContent(nil);
  if FDCompDevice <> nil then
    FDCompDevice.Commit;
  FSwapChain := nil;
end;

function TDxgiOverlayEngine.Initialize(TargetHwnd: HWND; Width, Height: Integer): Boolean;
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
    FLastError := 'Не удалось получить IDXGIDevice';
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

function TDxgiOverlayEngine.CreateSwapChainAndTarget: Boolean;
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

function TDxgiOverlayEngine.RecreateRenderTarget: Boolean;
var
  hr: HRESULT;
  Surface: IDXGISurface;
  Props: D2D1_RENDER_TARGET_PROPERTIES;
begin
  Result := False;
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
  Props.dpiX := FDpiX;
  Props.dpiY := FDpiY;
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

procedure TDxgiOverlayEngine.Resize(Width, Height: Integer);
var
  hr: HRESULT;
begin
  if not FInitialized then
    Exit;

  FWidth := Max(1, Width);
  FHeight := Max(1, Height);

  FRenderTarget := nil;
  if FSwapChain <> nil then
  begin
    hr := FSwapChain.ResizeBuffers(0, FWidth, FHeight, DXGI_FORMAT_UNKNOWN, 0);
    if Succeeded(hr) then
    begin
      RecreateRenderTarget;
      Render;
    end;
  end;
end;

procedure TDxgiOverlayEngine.DrawShapeItem(const Item: TOverlayShape);
var
  Brush: ID2D1SolidColorBrush;
  TextFormat: IDWriteTextFormat;
  L, T, R, B: Single;
  CX, CY, Rad: Single;
  hr: HRESULT;
  ClearColor: D2D1_COLOR_F;
begin
  if FRenderTarget = nil then
    Exit;

  hr := FRenderTarget.CreateSolidColorBrush(Item.Color, nil, Brush);
  if Failed(hr) or (Brush = nil) then
    Exit;

  case Item.Kind of
    oskLine:
      begin
        FRenderTarget.DrawLine(
          D2D1Point2F(Item.X1, Item.Y1),
          D2D1Point2F(Item.X2, Item.Y2),
          Brush,
          Max(1.0, Item.StrokeWidth),
          nil
        );
      end;

    oskRect:
      begin
        L := Min(Item.X1, Item.X2);
        R := Max(Item.X1, Item.X2);
        T := Min(Item.Y1, Item.Y2);
        B := Max(Item.Y1, Item.Y2);
        if Item.Filled then
        begin
          ClearColor := Item.Color;
          ClearColor.a := ClearColor.a * 0.25;
          Brush.SetColor(ClearColor);
          FRenderTarget.FillRectangle(D2D1RectF(L, T, R, B), Brush);
          Brush.SetColor(Item.Color);
        end;
        FRenderTarget.DrawRectangle(
          D2D1RectF(L, T, R, B),
          Brush,
          Max(1.0, Item.StrokeWidth),
          nil
        );
      end;

    oskCircle:
      begin
        CX := Item.X1;
        CY := Item.Y1;
        Rad := Hypot(Item.X2 - Item.X1, Item.Y2 - Item.Y1);
        if Rad > 0.5 then
        begin
          if Item.Filled then
          begin
            ClearColor := Item.Color;
            ClearColor.a := ClearColor.a * 0.25;
            Brush.SetColor(ClearColor);
            FRenderTarget.FillEllipse(D2D1Ellipse(CX, CY, Rad, Rad), Brush);
            Brush.SetColor(Item.Color);
          end;
          FRenderTarget.DrawEllipse(
            D2D1Ellipse(CX, CY, Rad, Rad),
            Brush,
            Max(1.0, Item.StrokeWidth),
            nil
          );
        end;
      end;

    oskText:
      begin
        if Item.Text <> '' then
        begin
          hr := FDWriteFactory.CreateTextFormat(
            'Segoe UI',
            nil,
            DWRITE_FONT_WEIGHT_BOLD,
            DWRITE_FONT_STYLE_NORMAL,
            DWRITE_FONT_STRETCH_NORMAL,
            Max(8.0, Item.FontSize),
            'ru-RU',
            TextFormat
          );
          if Succeeded(hr) and (TextFormat <> nil) then
          begin
            FRenderTarget.DrawText(
              PWideChar(Item.Text),
              Length(Item.Text),
              TextFormat,
              D2D1RectF(Item.X1, Item.Y1, FWidth, FHeight),
              Brush,
              D2D1_DRAW_TEXT_OPTIONS_NONE,
              DWRITE_MEASURING_MODE_NATURAL
            );
          end;
        end;
      end;
  end;
end;

procedure TDxgiOverlayEngine.Render;
var
  ClearColor: D2D1_COLOR_F;
  I: Integer;
  hr: HRESULT;
begin
  if not FInitialized then
    Exit;

  if FRenderTarget = nil then
  begin
    if not RecreateRenderTarget then
      Exit;
  end;

  FRenderTarget.BeginDraw;
  try
    ClearColor.r := 0;
    ClearColor.g := 0;
    ClearColor.b := 0;
    ClearColor.a := 0;
    FRenderTarget.Clear(ClearColor);

    for I := 0 to FShapes.Count - 1 do
      DrawShapeItem(FShapes[I]);

    if FHasPreview then
      DrawShapeItem(FPreviewShape);
  finally
    hr := FRenderTarget.EndDraw;
  end;

  if hr = D2DERR_RECREATE_TARGET then
  begin
    RecreateRenderTarget;
    Exit;
  end;

  if FSwapChain <> nil then
    FSwapChain.Present(1, 0);
end;

procedure TDxgiOverlayEngine.AddShape(const Shape: TOverlayShape);
begin
  FShapes.Add(Shape);
  Render;
end;

procedure TDxgiOverlayEngine.SetPreview(const Shape: TOverlayShape);
begin
  FPreviewShape := Shape;
  FHasPreview := True;
  Render;
end;

procedure TDxgiOverlayEngine.ClearPreview;
begin
  if FHasPreview then
  begin
    FHasPreview := False;
    Render;
  end;
end;

procedure TDxgiOverlayEngine.UndoLast;
begin
  if FShapes.Count > 0 then
  begin
    FShapes.Delete(FShapes.Count - 1);
    Render;
  end;
end;

procedure TDxgiOverlayEngine.ClearAll;
begin
  FShapes.Clear;
  FHasPreview := False;
  Render;
end;

function TDxgiOverlayEngine.ShapeCount: Integer;
begin
  Result := FShapes.Count;
end;

end.
