unit DxgiScreenOverlay;

interface

uses
  Winapi.Windows,
  Winapi.Messages,
  System.SysUtils,
  System.Classes,
  DxgiDraw,
  DxgiFrame;

type
  TRenderCallback = procedure;
  TRenderMethodCallback = procedure of object;

  TDxgiScreenOverlay = class
  private
    FHwnd: Winapi.Windows.HWND;
    FClassName: string;
    FDraw: TDxgiDraw;
    FInfo: TDrawInfo;
    FTargetTitle: string;
    FFullScreen: Boolean;
    FOnRenderProc: TRenderCallback;
    FOnRenderMethod: TRenderMethodCallback;

    function CreateOverlayWindow(X, Y, W, H: Integer): Boolean;
    procedure DestroyOverlayWindow;
    function GetScreenRect(out R: TRect): Boolean;
  public
    constructor Create;
    destructor Destroy; override;

    // Запускает сквозной оверлей поверх всего экрана или поверх окна с указанным заголовком
    function Start(const TargetWindowTitle: string = ''): Boolean;
    procedure Stop;

    // Синхронизирует размер/позицию с целевым окном (или экраном) и вызывает рендер
    procedure RenderFrame;
    procedure UpdateBounds;

    // Быстрый глобальный рендер без создания собственного класса
    property Draw: TDxgiDraw read FDraw;
    property Info: TDrawInfo read FInfo;
    property Hwnd: Winapi.Windows.HWND read FHwnd;
    property TargetTitle: string read FTargetTitle write FTargetTitle;
    property OnRenderProc: TRenderCallback read FOnRenderProc write FOnRenderProc;
    property OnRenderMethod: TRenderMethodCallback read FOnRenderMethod write FOnRenderMethod;
  end;


var
  Overlay: TDxgiScreenOverlay = nil;
  Draw: TDxgiDraw = nil;
  Frame: TDxgiFrame = nil;
  Info: TDrawInfo;

implementation

const
  WS_EX_NOREDIRECTIONBITMAP = $00200000;

function OverlayWndProc(Wnd: HWND; Msg: UINT; wParam: WPARAM; lParam: LPARAM): LRESULT; stdcall;
begin
  case Msg of
    WM_NCHITTEST:
      Result := HTTRANSPARENT;
    WM_ERASEBKGND:
      Result := 1;
    WM_MOUSEACTIVATE:
      Result := MA_NOACTIVATE;
  else
    Result := DefWindowProcW(Wnd, Msg, wParam, lParam);
  end;
end;

{ TDxgiScreenOverlay }

constructor TDxgiScreenOverlay.Create;
begin
  inherited Create;
  FDraw := TDxgiDraw.Create;
  FClassName := 'DxgiScreenOverlayClass_' + IntToHex(GetCurrentProcessId, 8) +
    '_' + IntToHex(NativeUInt(Self), 8);
  FFullScreen := True;
end;

destructor TDxgiScreenOverlay.Destroy;
begin
  Stop;
  FDraw.Free;
  inherited Destroy;
end;

function TDxgiScreenOverlay.GetScreenRect(out R: TRect): Boolean;
var
  GameHwnd: Winapi.Windows.HWND;
  ClientR: TRect;
  Pt: TPoint;
begin
  if FTargetTitle <> '' then
  begin
    GameHwnd := FindWindowW(nil, PWideChar(FTargetTitle));
    if (GameHwnd <> 0) and IsWindowVisible(GameHwnd) and (not IsIconic(GameHwnd)) then
    begin
      if GetClientRect(GameHwnd, ClientR) then
      begin
        Pt.X := ClientR.Left;
        Pt.Y := ClientR.Top;
        ClientToScreen(GameHwnd, Pt);
        R.Left := Pt.X;
        R.Top := Pt.Y;
        R.Right := Pt.X + (ClientR.Right - ClientR.Left);
        R.Bottom := Pt.Y + (ClientR.Bottom - ClientR.Top);
        FFullScreen := False;
        Exit(True);
      end;
    end;
  end;

  R.Left := GetSystemMetrics(SM_XVIRTUALSCREEN);
  R.Top := GetSystemMetrics(SM_YVIRTUALSCREEN);
  R.Right := R.Left + GetSystemMetrics(SM_CXVIRTUALSCREEN);
  R.Bottom := R.Top + GetSystemMetrics(SM_CYVIRTUALSCREEN);
  if (R.Right - R.Left <= 0) or (R.Bottom - R.Top <= 0) then
  begin
    R.Left := 0;
    R.Top := 0;
    R.Right := GetSystemMetrics(SM_CXSCREEN);
    R.Bottom := GetSystemMetrics(SM_CYSCREEN);
  end;
  FFullScreen := True;
  Result := True;
end;

function TDxgiScreenOverlay.CreateOverlayWindow(X, Y, W, H: Integer): Boolean;
var
  WC: TWndClassExW;
begin
  FillChar(WC, SizeOf(WC), 0);
  WC.cbSize := SizeOf(WC);
  WC.style := CS_HREDRAW or CS_VREDRAW;
  WC.lpfnWndProc := @OverlayWndProc;
  WC.hInstance := HInstance;
  WC.lpszClassName := PWideChar(FClassName);
  RegisterClassExW(WC);

  FHwnd := CreateWindowExW(
    WS_EX_TOPMOST or WS_EX_LAYERED or WS_EX_TRANSPARENT or
    WS_EX_TOOLWINDOW or WS_EX_NOACTIVATE or WS_EX_NOREDIRECTIONBITMAP,
    PWideChar(FClassName),
    'DXGI Overlay',
    WS_POPUP,
    X, Y, W, H,
    0, 0, HInstance, nil
  );

  Result := FHwnd <> 0;
  if Result then
  begin
    SetLayeredWindowAttributes(FHwnd, 0, 255, LWA_ALPHA);
    ShowWindow(FHwnd, SW_SHOWNOACTIVATE);
    SetWindowPos(FHwnd, HWND_TOPMOST, X, Y, W, H,
      SWP_NOACTIVATE or SWP_SHOWWINDOW);
  end;
end;

procedure TDxgiScreenOverlay.DestroyOverlayWindow;
begin
  if FHwnd <> 0 then
  begin
    DestroyWindow(FHwnd);
    FHwnd := 0;
  end;
  UnregisterClassW(PWideChar(FClassName), HInstance);
end;

function TDxgiScreenOverlay.Start(const TargetWindowTitle: string): Boolean;
var
  R: TRect;
  W, H: Integer;
begin
  Stop;
  FTargetTitle := TargetWindowTitle;
  GetScreenRect(R);
  W := R.Right - R.Left;
  H := R.Bottom - R.Top;
  if W < 1 then W := 1;
  if H < 1 then H := 1;

  FInfo.Left := R.Left;
  FInfo.Top := R.Top;
  FInfo.Width := W;
  FInfo.Height := H;

  if not CreateOverlayWindow(R.Left, R.Top, W, H) then
    Exit(False);

  Result := FDraw.Initialize(FHwnd, W, H, R.Left, R.Top);
  if not Result then
    DestroyOverlayWindow;
end;

procedure TDxgiScreenOverlay.Stop;
begin
  DestroyOverlayWindow;
end;

procedure TDxgiScreenOverlay.UpdateBounds;
var
  R: TRect;
  W, H: Integer;
begin
  if FHwnd = 0 then
    Exit;

  GetScreenRect(R);
  W := R.Right - R.Left;
  H := R.Bottom - R.Top;
  if (W < 1) or (H < 1) then
    Exit;

  if (R.Left <> FInfo.Left) or (R.Top <> FInfo.Top) or
     (W <> FInfo.Width) or (H <> FInfo.Height) then
  begin
    FInfo.Left := R.Left;
    FInfo.Top := R.Top;
    FInfo.Width := W;
    FInfo.Height := H;
    SetWindowPos(FHwnd, HWND_TOPMOST, R.Left, R.Top, W, H, SWP_NOACTIVATE);
    FDraw.Resize(W, H, R.Left, R.Top);
  end
  else
  begin
    SetWindowPos(FHwnd, HWND_TOPMOST, 0, 0, 0, 0,
      SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE);
  end;
end;

procedure TDxgiScreenOverlay.RenderFrame;
begin
  if (FHwnd = 0) or (not FDraw.Initialized) then
    Exit;

  UpdateBounds;

  DxgiScreenOverlay.Draw := FDraw;
  DxgiScreenOverlay.Info := FInfo;

  if FDraw.BeginScene then
  try
    if Assigned(FOnRenderProc) then
      FOnRenderProc;
    if Assigned(FOnRenderMethod) then
      FOnRenderMethod;
  finally
    FDraw.EndScene(1);
  end;
end;

initialization
  Overlay := TDxgiScreenOverlay.Create;
  Draw := Overlay.Draw;
  Frame := TDxgiFrame.Create(Draw);

finalization
  FreeAndNil(Frame);
  Draw := nil;
  FreeAndNil(Overlay);

end.
