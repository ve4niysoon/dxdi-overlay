unit DCompApi;

interface

uses
  Winapi.Windows, Winapi.DXGI;

const
  DCOMP_DLL = 'dcomp.dll';

  SID_IDCompositionDevice = '{C37EA93A-E7AA-450D-B16F-9746CB0407F3}';
  SID_IDCompositionTarget = '{EACDD04C-117E-4E17-88F4-D1B12B0E3D89}';
  SID_IDCompositionVisual = '{4D93059D-097B-4651-9A60-F0F25116E2F3}';

type
  IDCompositionDevice = interface;
  IDCompositionTarget = interface;
  IDCompositionVisual = interface;

  IDCompositionVisual = interface(IUnknown)
    [SID_IDCompositionVisual]
    function SetOffsetX(offsetX: Single): HRESULT; stdcall;
    function SetOffsetX_Anim(animation: IUnknown): HRESULT; stdcall;
    function SetOffsetY(offsetY: Single): HRESULT; stdcall;
    function SetOffsetY_Anim(animation: IUnknown): HRESULT; stdcall;
    function SetTransform(matrix: Pointer): HRESULT; stdcall;
    function SetTransform_Obj(transform: IUnknown): HRESULT; stdcall;
    function SetTransformParent(visual: IDCompositionVisual): HRESULT; stdcall;
    function SetEffect(effect: IUnknown): HRESULT; stdcall;
    function SetBitmapInterpolationMode(interpolationMode: DWORD): HRESULT; stdcall;
    function SetBorderMode(borderMode: DWORD): HRESULT; stdcall;
    function SetClip(rect: Pointer): HRESULT; stdcall;
    function SetClip_Obj(clip: IUnknown): HRESULT; stdcall;
    function SetContent(content: IUnknown): HRESULT; stdcall;
    function AddVisual(visual: IDCompositionVisual; insertAbove: BOOL;
      referenceVisual: IDCompositionVisual): HRESULT; stdcall;
    function RemoveVisual(visual: IDCompositionVisual): HRESULT; stdcall;
    function RemoveAllVisuals: HRESULT; stdcall;
    function SetCompositeMode(compositeMode: DWORD): HRESULT; stdcall;
  end;

  IDCompositionTarget = interface(IUnknown)
    [SID_IDCompositionTarget]
    function SetRoot(visual: IDCompositionVisual): HRESULT; stdcall;
  end;

  IDCompositionDevice = interface(IUnknown)
    [SID_IDCompositionDevice]
    function Commit: HRESULT; stdcall;
    function WaitForCommitCompletion: HRESULT; stdcall;
    function GetFrameStatistics(statistics: Pointer): HRESULT; stdcall;
    function CreateTargetForHwnd(hwnd: HWND; topmost: BOOL;
      out target: IDCompositionTarget): HRESULT; stdcall;
    function CreateVisual(out visual: IDCompositionVisual): HRESULT; stdcall;
    function CreateSurface(width, height: UINT; pixelFormat: DWORD;
      alphaMode: DWORD; out surface: IUnknown): HRESULT; stdcall;
    function CreateVirtualSurface(initialWidth, initialHeight: UINT;
      pixelFormat: DWORD; alphaMode: DWORD; out virtualSurface: IUnknown): HRESULT; stdcall;
    function CreateSurfaceFromHandle(handle: THandle; out surface: IUnknown): HRESULT; stdcall;
    function CreateSurfaceFromHwnd(hwnd: HWND; out surface: IUnknown): HRESULT; stdcall;
    function CreateTranslateTransform(out transform: IUnknown): HRESULT; stdcall;
    function CreateScaleTransform(out transform: IUnknown): HRESULT; stdcall;
    function CreateRotateTransform(out transform: IUnknown): HRESULT; stdcall;
    function CreateSkewTransform(out transform: IUnknown): HRESULT; stdcall;
    function CreateMatrixTransform(out transform: IUnknown): HRESULT; stdcall;
    function CreateTransformGroup(transforms: Pointer; elements: UINT;
      out transformGroup: IUnknown): HRESULT; stdcall;
    function CreateTranslateTransform3D(out transform3D: IUnknown): HRESULT; stdcall;
    function CreateScaleTransform3D(out transform3D: IUnknown): HRESULT; stdcall;
    function CreateRotateTransform3D(out transform3D: IUnknown): HRESULT; stdcall;
    function CreateMatrixTransform3D(out transform3D: IUnknown): HRESULT; stdcall;
    function CreateTransform3DGroup(transforms3D: Pointer; elements: UINT;
      out transform3DGroup: IUnknown): HRESULT; stdcall;
    function CreateEffectGroup(out effectGroup: IUnknown): HRESULT; stdcall;
    function CreateRectangleClip(out clip: IUnknown): HRESULT; stdcall;
    function CreateAnimation(out animation: IUnknown): HRESULT; stdcall;
    function CheckDeviceState(out pfValid: BOOL): HRESULT; stdcall;
  end;

function DCompositionCreateDevice(dxgiDevice: IDXGIDevice; const iid: TGUID;
  out dcompositionDevice): HRESULT; stdcall; external DCOMP_DLL delayed;

implementation

end.
