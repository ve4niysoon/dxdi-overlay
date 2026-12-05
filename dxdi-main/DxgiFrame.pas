unit DxgiFrame;

interface

uses
  Winapi.Windows,
  Winapi.DXGI,
  Winapi.DXGI1_2,
  Winapi.DxgiFormat,
  Winapi.DxgiType,
  Winapi.D3D11,
  Winapi.D3DCommon,
  System.SysUtils,
  System.Math,
  DxgiDraw;

type
  TFrameBuffer = TBytes;

  TDxgiFrame = class
  private
    FDraw: TDxgiDraw;
    FOutputDupl: IDXGIOutputDuplication;
    FDuplWidth: Integer;
    FDuplHeight: Integer;
    FDuplInitialized: Boolean;
    FOutputIndex: Integer;
    FLastError: string;

    // Кэш staging-текстуры для захвата области
    FStagingTex: ID3D11Texture2D;
    FStagingW: Integer;
    FStagingH: Integer;
    FStagingFormat: DXGI_FORMAT;

    function EnsureDuplication: Boolean;
    function EnsureStagingTexture(W, H: Integer; Format: DXGI_FORMAT): Boolean;
    procedure ReleaseDuplication;
    function CaptureViaGDI(X, Y, W, H: Integer; Format: DXGI_FORMAT; out Buffer: TBytes): Boolean;
  public
    constructor Create(ADraw: TDxgiDraw = nil);
    destructor Destroy; override;

    procedure AttachDraw(ADraw: TDxgiDraw);

    // Захват области экрана (X, Y, W, H) в указанный формат (например DXGI_FORMAT_B8G8R8A8_UNORM)
    function Get(X, Y, W, H: Integer; Format: DXGI_FORMAT; out Buffer: TBytes): Boolean; overload;
    function Get(X, Y, W, H: Integer; Format: DXGI_FORMAT = DXGI_FORMAT_B8G8R8A8_UNORM): TBytes; overload;

    // Вывод буфера в указанную область оверлея (используйте внутри OnRenderProc / BeginScene..EndScene)
    procedure Put(X, Y, W, H: Single; Format: DXGI_FORMAT; const Buffer: TBytes; Opacity: Single = 1.0); overload;
    procedure Put(X, Y, W, H: Single; Format: DXGI_FORMAT; const Buffer: Pointer; Pitch: Integer = 0; Opacity: Single = 1.0); overload;

    property OutputIndex: Integer read FOutputIndex write FOutputIndex;
    property LastError: string read FLastError;
  end;

implementation

const
  CAPTUREBLT = $40000000;
  DXGI_ERROR_ACCESS_LOST = HRESULT($887A0026);

function BytesPerPixel(Format: DXGI_FORMAT): Integer;
begin
  case Format of
    DXGI_FORMAT_R16G16B16A16_FLOAT: Result := 8;
    DXGI_FORMAT_R32G32B32A32_FLOAT: Result := 16;
  else
    Result := 4; // B8G8R8A8_UNORM / R8G8B8A8_UNORM
  end;
end;

{ TDxgiFrame }

constructor TDxgiFrame.Create(ADraw: TDxgiDraw);
begin
  inherited Create;
  FDraw := ADraw;
  FOutputIndex := 0;
end;

destructor TDxgiFrame.Destroy;
begin
  ReleaseDuplication;
  FStagingTex := nil;
  inherited Destroy;
end;

procedure TDxgiFrame.AttachDraw(ADraw: TDxgiDraw);
begin
  if FDraw <> ADraw then
  begin
    ReleaseDuplication;
    FStagingTex := nil;
    FDraw := ADraw;
  end;
end;

procedure TDxgiFrame.ReleaseDuplication;
begin
  FOutputDupl := nil;
  FDuplInitialized := False;
end;

function TDxgiFrame.EnsureDuplication: Boolean;
var
  Adapter: IDXGIAdapter;
  Output: IDXGIOutput;
  Output1: IDXGIOutput1;
  DuplDesc: DXGI_OUTDUPL_DESC;
  hr: HRESULT;
begin
  if FDuplInitialized and (FOutputDupl <> nil) then
    Exit(True);

  Result := False;
  if (FDraw = nil) or (not FDraw.Initialized) or (FDraw.DXGIDevice = nil) then
  begin
    FLastError := 'DxgiDraw is not initialized';
    Exit;
  end;

  hr := FDraw.DXGIDevice.GetAdapter(Adapter);
  if Failed(hr) or (Adapter = nil) then
  begin
    FLastError := Format('GetAdapter failed: 0x%.8x', [hr]);
    Exit;
  end;

  hr := Adapter.EnumOutputs(FOutputIndex, Output);
  if Failed(hr) or (Output = nil) then
  begin
    FLastError := Format('EnumOutputs(%d) failed: 0x%.8x', [FOutputIndex, hr]);
    Exit;
  end;

  if not Supports(Output, IDXGIOutput1, Output1) then
  begin
    FLastError := 'IDXGIOutput1 is not supported';
    Exit;
  end;

  hr := Output1.DuplicateOutput(FDraw.D3DDevice, FOutputDupl);
  if Failed(hr) or (FOutputDupl = nil) then
  begin
    FLastError := Format('DuplicateOutput failed: 0x%.8x', [hr]);
    Exit;
  end;

  FOutputDupl.GetDesc(DuplDesc);
  FDuplWidth := DuplDesc.ModeDesc.Width;
  FDuplHeight := DuplDesc.ModeDesc.Height;
  FDuplInitialized := True;
  Result := True;
end;

function TDxgiFrame.EnsureStagingTexture(W, H: Integer; Format: DXGI_FORMAT): Boolean;
var
  Desc: D3D11_TEXTURE2D_DESC;
  hr: HRESULT;
begin
  if (FStagingTex <> nil) and (FStagingW = W) and (FStagingH = H) and (FStagingFormat = Format) then
    Exit(True);

  FStagingTex := nil;
  FillChar(Desc, SizeOf(Desc), 0);
  Desc.Width := Cardinal(W);
  Desc.Height := Cardinal(H);
  Desc.MipLevels := 1;
  Desc.ArraySize := 1;
  Desc.Format := Format;
  Desc.SampleDesc.Count := 1;
  Desc.SampleDesc.Quality := 0;
  Desc.Usage := D3D11_USAGE_STAGING;
  Desc.BindFlags := 0;
  Desc.CPUAccessFlags := D3D11_CPU_ACCESS_READ;
  Desc.MiscFlags := 0;

  hr := FDraw.D3DDevice.CreateTexture2D(Desc, nil, FStagingTex);
  Result := Succeeded(hr) and (FStagingTex <> nil);
  if Result then
  begin
    FStagingW := W;
    FStagingH := H;
    FStagingFormat := Format;
  end
  else
    FLastError := System.SysUtils.Format('CreateTexture2D(STAGING) failed: 0x%.8x', [hr]);
end;

function TDxgiFrame.CaptureViaGDI(X, Y, W, H: Integer; Format: DXGI_FORMAT;
  out Buffer: TBytes): Boolean;
var
  ScreenDC, MemDC: HDC;
  Bmp, OldBmp: HBITMAP;
  BI: TBitmapInfo;
  RowBytes, I: Integer;
  Bits: Pointer;
  P: PByte;
begin
  Result := False;
  if (W <= 0) or (H <= 0) then
    Exit;

  RowBytes := W * 4;
  SetLength(Buffer, RowBytes * H);

  ScreenDC := GetDC(0);
  if ScreenDC = 0 then
    Exit;
  try
    MemDC := CreateCompatibleDC(ScreenDC);
    if MemDC = 0 then
      Exit;
    try
      FillChar(BI, SizeOf(BI), 0);
      BI.bmiHeader.biSize := SizeOf(BITMAPINFOHEADER);
      BI.bmiHeader.biWidth := W;
      BI.bmiHeader.biHeight := -H;
      BI.bmiHeader.biPlanes := 1;
      BI.bmiHeader.biBitCount := 32;
      BI.bmiHeader.biCompression := BI_RGB;

      Bits := nil;
      Bmp := CreateDIBSection(ScreenDC, BI, DIB_RGB_COLORS, Bits, 0, 0);
      if (Bmp = 0) or (Bits = nil) then
        Exit;
      try
        OldBmp := SelectObject(MemDC, Bmp);
        BitBlt(MemDC, 0, 0, W, H, ScreenDC, X, Y, SRCCOPY or CAPTUREBLT);
        SelectObject(MemDC, OldBmp);

        Move(Bits^, Buffer[0], RowBytes * H);

        P := @Buffer[0];
        if Format = Winapi.DxgiFormat.DXGI_FORMAT_R8G8B8A8_UNORM then
        begin
          for I := 0 to (W * H) - 1 do
          begin
            // B,G,R,A -> R,G,B,255
            var Tmp := P[0];
            P[0] := P[2];
            P[2] := Tmp;
            P[3] := 255;
            Inc(P, 4);
          end;
        end
        else
        begin
          for I := 0 to (W * H) - 1 do
          begin
            P[3] := 255;
            Inc(P, 4);
          end;
        end;
        Result := True;
      finally
        DeleteObject(Bmp);
      end;
    finally
      DeleteDC(MemDC);
    end;
  finally
    ReleaseDC(0, ScreenDC);
  end;
end;

function TDxgiFrame.Get(X, Y, W, H: Integer; Format: DXGI_FORMAT;
  out Buffer: TBytes): Boolean;
var
  FrameInfo: DXGI_OUTDUPL_FRAME_INFO;
  DesktopRes: IDXGIResource;
  DesktopTex: ID3D11Texture2D;
  SrcBox: D3D11_BOX;
  Mapped: D3D11_MAPPED_SUBRESOURCE;
  hr: HRESULT;
  RowBytes, Row, Bpp: Integer;
  SrcPtr, DstPtr: PByte;
  SrcX, SrcY, CopyW, CopyH: Integer;
begin
  Result := False;
  FLastError := '';
  if (W <= 0) or (H <= 0) then
    Exit;

  Bpp := BytesPerPixel(Format);
  RowBytes := W * Bpp;

  if EnsureDuplication then
  begin
    DesktopRes := nil;
    hr := FOutputDupl.AcquireNextFrame(16, FrameInfo, DesktopRes);
    if Succeeded(hr) and (DesktopRes <> nil) then
    begin
      try
        if Supports(DesktopRes, ID3D11Texture2D, DesktopTex) then
        begin
          SrcX := Max(0, X);
          SrcY := Max(0, Y);
          CopyW := Min(W, FDuplWidth - SrcX);
          CopyH := Min(H, FDuplHeight - SrcY);

          if (CopyW > 0) and (CopyH > 0) and EnsureStagingTexture(CopyW, CopyH, Format) then
          begin
            SrcBox.left := Cardinal(SrcX);
            SrcBox.top := Cardinal(SrcY);
            SrcBox.front := 0;
            SrcBox.right := Cardinal(SrcX + CopyW);
            SrcBox.bottom := Cardinal(SrcY + CopyH);
            SrcBox.back := 1;

            FDraw.D3DContext.CopySubresourceRegion(
              FStagingTex, 0, 0, 0, 0, DesktopTex, 0, @SrcBox
            );

            hr := FDraw.D3DContext.Map(FStagingTex, 0, D3D11_MAP_READ, 0, Mapped);
            if Succeeded(hr) then
            try
              SetLength(Buffer, RowBytes * H);
              FillChar(Buffer[0], Length(Buffer), 0);
              SrcPtr := PByte(Mapped.pData);
              DstPtr := @Buffer[0];
              for Row := 0 to CopyH - 1 do
              begin
                Move(SrcPtr^, DstPtr^, CopyW * Bpp);
                Inc(SrcPtr, Mapped.RowPitch);
                Inc(DstPtr, RowBytes);
              end;
              Result := True;
            finally
              FDraw.D3DContext.Unmap(FStagingTex, 0);
            end;
          end;
        end;
      finally
        FOutputDupl.ReleaseFrame;
      end;

      if Result then
        Exit;
    end
    else if (hr = DXGI_ERROR_ACCESS_LOST) then
      ReleaseDuplication;
  end;

  Result := CaptureViaGDI(X, Y, W, H, Format, Buffer);
end;

function TDxgiFrame.Get(X, Y, W, H: Integer; Format: DXGI_FORMAT): TBytes;
begin
  if not Get(X, Y, W, H, Format, Result) then
    SetLength(Result, 0);
end;

procedure TDxgiFrame.Put(X, Y, W, H: Single; Format: DXGI_FORMAT;
  const Buffer: TBytes; Opacity: Single);
begin
  if Length(Buffer) = 0 then
    Exit;
  Put(X, Y, W, H, Format, @Buffer[0], 0, Opacity);
end;

procedure TDxgiFrame.Put(X, Y, W, H: Single; Format: DXGI_FORMAT;
  const Buffer: Pointer; Pitch: Integer; Opacity: Single);
begin
  if (FDraw = nil) or (Buffer = nil) then
    Exit;
  FDraw.DrawBitmapFromBuffer(X, Y, Round(W), Round(H), Format, Buffer, Pitch, Opacity);
end;

end.
