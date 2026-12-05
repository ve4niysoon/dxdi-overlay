program GameOverlayExample;

{$APPTYPE CONSOLE}

uses
  Winapi.Windows,
  Winapi.DxgiFormat,
  System.SysUtils,
  DCompApi in '..\dxdi-main\DCompApi.pas',
  DxgiDraw in '..\dxdi-main\DxgiDraw.pas',
  DxgiFrame in '..\dxdi-main\DxgiFrame.pas',
  DxgiScreenOverlay in '..\dxdi-main\DxgiScreenOverlay.pas';

procedure Render_Debug;
const
  FontSpacing = 10;
var
  Cur: TPoint;
  Buf: TBytes;
  PipX, PipY: Integer;
begin
  Draw.Text(Info.Width - 110, 20 + (FontSpacing * 1), '===============', D3DCOLOR_RGBA($7F, $7F, $7F, $FF));
  Draw.Text(Info.Width - 110, 20 + (FontSpacing * 2), 'Debug:', D3DCOLOR_RGBA($FF, $FF, $FF, $FF));
  Draw.Text(Info.Width - 110, 20 + (FontSpacing * 3), '===============', D3DCOLOR_RGBA($7F, $7F, $7F, $FF));

  Draw.FillRGB(Info.Width - 110, 20 + (FontSpacing * 5), 50, 10, D3DCOLOR_RGBA($7F, $00, $00, $FF));
  Draw.Box(Info.Width - 60, 20 + (FontSpacing * 5), 50, 10, 1, D3DCOLOR_RGBA($00, $00, $FF, $FF));

  Draw.Line(Info.Width - 110, 20 + (FontSpacing * 7), Info.Width - 10, 20 + (FontSpacing * 7), D3DCOLOR_RGBA($00, $00, $FF, $FF));
  Draw.Circle(Info.Width - 60, 20 + (FontSpacing * 7) + 50, 40, D3DCOLOR_RGBA($00, $00, $FF, $FF));
  Draw.Text(Info.Width - 110, 20 + (FontSpacing * 8) + 80, '===============', D3DCOLOR_RGBA($7F, $7F, $7F, $FF));

  // Картинка-в-картинке: область 100x100 вокруг курсора в правый верхний угол ниже надписей
  PipX := Info.Width - 110;
  PipY := 20 + (FontSpacing * 8) + 100;
  if GetCursorPos(Cur) then
  begin
    if Frame.Get(Cur.X - 50, Cur.Y - 50, 100, 100, DXGI_FORMAT_B8G8R8A8_UNORM, Buf) then
    begin
      Frame.Put(PipX, PipY, 100, 100, DXGI_FORMAT_B8G8R8A8_UNORM, Buf);
      Draw.Box(PipX, PipY, 100, 100, 1, D3DCOLOR_RGBA($00, $FF, $00, $FF));
      // Перекрестие в центре PiP
      Draw.Line(PipX + 45, PipY + 50, PipX + 55, PipY + 50, D3DCOLOR_RGBA($FF, $00, $00, $FF));
      Draw.Line(PipX + 50, PipY + 45, PipX + 50, PipY + 55, D3DCOLOR_RGBA($FF, $00, $00, $FF));
    end;
  end;
end;

var
  Msg: TMsg;
begin
  SetProcessDPIAware;

  if not Overlay.Start('') then
  begin
    Writeln('DXGI Init Error: ', Overlay.Draw.LastError);
    Halt(1);
  end;

  Overlay.Draw.SetDefaultFont('Consolas', 12);
  Overlay.OnRenderProc := Render_Debug;

  Writeln('DXGI Overlay running (', Overlay.Info.Width, 'x', Overlay.Info.Height, '). Press ESC to exit.');

  while (GetAsyncKeyState(VK_ESCAPE) and $8000) = 0 do
  begin
    while PeekMessage(Msg, 0, 0, 0, PM_REMOVE) do
    begin
      TranslateMessage(Msg);
      DispatchMessage(Msg);
    end;
    Overlay.RenderFrame;
    Sleep(16);
  end;
end.
