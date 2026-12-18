// Minimal declarations for the public PDFium C ABI used by PixelKit.
// Checked against the pinned PDFium and pdfium_dart 0.4.4 declarations.
// Binding attribution: docs/third-party/pdfium_dart-0.4.4-LICENSE.txt.
// No native-assets hook, installer, HTTP client or high-level viewer.
// ignore_for_file: non_constant_identifier_names, constant_identifier_names, camel_case_types
import 'dart:ffi' as ffi;

typedef FPDF_DOCUMENT = ffi.Pointer<ffi.Void>;
typedef FPDF_PAGE = ffi.Pointer<ffi.Void>;
typedef FPDF_PAGEOBJECT = ffi.Pointer<ffi.Void>;
typedef FPDF_BYTESTRING = ffi.Pointer<ffi.Char>;
typedef FPDF_BOOL = ffi.Int;
typedef FPDF_DWORD = ffi.UnsignedLong;
typedef FPDF_FILEWRITE = FPDF_FILEWRITE_;

final class FPDF_FILEWRITE_ extends ffi.Struct {
  @ffi.Int()
  external int version;
  external ffi.Pointer<
    ffi.NativeFunction<
      ffi.Int Function(
        ffi.Pointer<FPDF_FILEWRITE_>,
        ffi.Pointer<ffi.Void>,
        ffi.UnsignedLong,
      )
    >
  >
  WriteBlock;
}

const FPDF_ERR_PASSWORD = 4;
const FPDF_ERR_SECURITY = 5;
const FPDF_PAGEOBJ_IMAGE = 3;
const FPDF_PAGEOBJ_FORM = 5;
const FPDF_NO_INCREMENTAL = 2;

/// Does not initialize PDFium or handle user bytes.
bool pdfiumSymbolsAvailable(String soname) {
  try {
    final library = ffi.DynamicLibrary.open(soname);
    return const [
      'FPDF_DestroyLibrary',
      'FPDF_LoadMemDocument64',
      'FPDF_GetLastError',
      'FPDF_GetSecurityHandlerRevision',
      'FPDF_DocumentHasValidCrossReferenceTable',
      'FPDF_GetFormType',
      'FPDF_GetSignatureCount',
      'FPDFDoc_GetJavaScriptActionCount',
      'FPDFDoc_GetAttachmentCount',
      'FPDF_GetPageCount',
      'FPDF_LoadPage',
      'FPDFPage_GetAnnotCount',
      'FPDF_ClosePage',
      'FPDF_CloseDocument',
      'FPDFPage_CountObjects',
      'FPDFPageObj_GetType',
      'FPDFImageObj_GetImagePixelSize',
      'FPDFFormObj_CountObjects',
      'FPDFFormObj_GetObject',
      'FPDFPage_GetObject',
      'FPDFPage_GetMediaBox',
      'FPDFPage_GetCropBox',
      'FPDF_GetPageWidthF',
      'FPDF_GetPageHeightF',
      'FPDFPage_GetRotation',
      'FPDFPage_GetBleedBox',
      'FPDFPage_GetTrimBox',
      'FPDFPage_GetArtBox',
      'FPDF_CreateNewDocument',
      'FPDF_ImportPagesByIndex',
      'FPDF_SaveAsCopy',
      'FPDF_InitLibrary',
    ].every(library.providesSymbol);
  } catch (_) {
    return false;
  }
}

final class PDFium {
  PDFium(this._library);
  final ffi.DynamicLibrary _library;
  late final FPDF_DestroyLibrary = _library
      .lookupFunction<ffi.Void Function(), void Function()>(
        'FPDF_DestroyLibrary',
      );
  late final FPDF_LoadMemDocument64 = _library
      .lookupFunction<
        FPDF_DOCUMENT Function(
          ffi.Pointer<ffi.Void>,
          ffi.Size,
          FPDF_BYTESTRING,
        ),
        FPDF_DOCUMENT Function(ffi.Pointer<ffi.Void>, int, FPDF_BYTESTRING)
      >('FPDF_LoadMemDocument64');
  late final FPDF_GetLastError = _library
      .lookupFunction<ffi.UnsignedLong Function(), int Function()>(
        'FPDF_GetLastError',
      );
  late final FPDF_GetSecurityHandlerRevision = _library
      .lookupFunction<
        ffi.Int Function(FPDF_DOCUMENT),
        int Function(FPDF_DOCUMENT)
      >('FPDF_GetSecurityHandlerRevision');
  late final FPDF_DocumentHasValidCrossReferenceTable = _library
      .lookupFunction<
        FPDF_BOOL Function(FPDF_DOCUMENT),
        int Function(FPDF_DOCUMENT)
      >('FPDF_DocumentHasValidCrossReferenceTable');
  late final FPDF_GetFormType = _library
      .lookupFunction<
        ffi.Int Function(FPDF_DOCUMENT),
        int Function(FPDF_DOCUMENT)
      >('FPDF_GetFormType');
  late final FPDF_GetSignatureCount = _library
      .lookupFunction<
        ffi.Int Function(FPDF_DOCUMENT),
        int Function(FPDF_DOCUMENT)
      >('FPDF_GetSignatureCount');
  late final FPDFDoc_GetJavaScriptActionCount = _library
      .lookupFunction<
        ffi.Int Function(FPDF_DOCUMENT),
        int Function(FPDF_DOCUMENT)
      >('FPDFDoc_GetJavaScriptActionCount');
  late final FPDFDoc_GetAttachmentCount = _library
      .lookupFunction<
        ffi.Int Function(FPDF_DOCUMENT),
        int Function(FPDF_DOCUMENT)
      >('FPDFDoc_GetAttachmentCount');
  late final FPDF_GetPageCount = _library
      .lookupFunction<
        ffi.Int Function(FPDF_DOCUMENT),
        int Function(FPDF_DOCUMENT)
      >('FPDF_GetPageCount');
  late final FPDF_LoadPage = _library
      .lookupFunction<
        FPDF_PAGE Function(FPDF_DOCUMENT, ffi.Int),
        FPDF_PAGE Function(FPDF_DOCUMENT, int)
      >('FPDF_LoadPage');
  late final FPDFPage_GetAnnotCount = _library
      .lookupFunction<ffi.Int Function(FPDF_PAGE), int Function(FPDF_PAGE)>(
        'FPDFPage_GetAnnotCount',
      );
  late final FPDF_ClosePage = _library
      .lookupFunction<ffi.Void Function(FPDF_PAGE), void Function(FPDF_PAGE)>(
        'FPDF_ClosePage',
      );
  late final FPDF_CloseDocument = _library
      .lookupFunction<
        ffi.Void Function(FPDF_DOCUMENT),
        void Function(FPDF_DOCUMENT)
      >('FPDF_CloseDocument');
  late final FPDFPage_CountObjects = _library
      .lookupFunction<ffi.Int Function(FPDF_PAGE), int Function(FPDF_PAGE)>(
        'FPDFPage_CountObjects',
      );
  late final FPDFPageObj_GetType = _library
      .lookupFunction<
        ffi.Int Function(FPDF_PAGEOBJECT),
        int Function(FPDF_PAGEOBJECT)
      >('FPDFPageObj_GetType');
  late final FPDFImageObj_GetImagePixelSize = _library
      .lookupFunction<
        FPDF_BOOL Function(
          FPDF_PAGEOBJECT,
          ffi.Pointer<ffi.UnsignedInt>,
          ffi.Pointer<ffi.UnsignedInt>,
        ),
        int Function(
          FPDF_PAGEOBJECT,
          ffi.Pointer<ffi.UnsignedInt>,
          ffi.Pointer<ffi.UnsignedInt>,
        )
      >('FPDFImageObj_GetImagePixelSize');
  late final FPDFFormObj_CountObjects = _library
      .lookupFunction<
        ffi.Int Function(FPDF_PAGEOBJECT),
        int Function(FPDF_PAGEOBJECT)
      >('FPDFFormObj_CountObjects');
  late final FPDFFormObj_GetObject = _library
      .lookupFunction<
        FPDF_PAGEOBJECT Function(FPDF_PAGEOBJECT, ffi.UnsignedLong),
        FPDF_PAGEOBJECT Function(FPDF_PAGEOBJECT, int)
      >('FPDFFormObj_GetObject');
  late final FPDFPage_GetObject = _library
      .lookupFunction<
        FPDF_PAGEOBJECT Function(FPDF_PAGE, ffi.Int),
        FPDF_PAGEOBJECT Function(FPDF_PAGE, int)
      >('FPDFPage_GetObject');
  late final FPDFPage_GetMediaBox = _library
      .lookupFunction<
        FPDF_BOOL Function(
          FPDF_PAGE,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
        ),
        int Function(
          FPDF_PAGE,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
        )
      >('FPDFPage_GetMediaBox');
  late final FPDFPage_GetCropBox = _library
      .lookupFunction<
        FPDF_BOOL Function(
          FPDF_PAGE,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
        ),
        int Function(
          FPDF_PAGE,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
        )
      >('FPDFPage_GetCropBox');
  late final FPDF_GetPageWidthF = _library
      .lookupFunction<
        ffi.Float Function(FPDF_PAGE),
        double Function(FPDF_PAGE)
      >('FPDF_GetPageWidthF');
  late final FPDF_GetPageHeightF = _library
      .lookupFunction<
        ffi.Float Function(FPDF_PAGE),
        double Function(FPDF_PAGE)
      >('FPDF_GetPageHeightF');
  late final FPDFPage_GetRotation = _library
      .lookupFunction<ffi.Int Function(FPDF_PAGE), int Function(FPDF_PAGE)>(
        'FPDFPage_GetRotation',
      );
  late final FPDFPage_GetBleedBox = _library
      .lookupFunction<
        FPDF_BOOL Function(
          FPDF_PAGE,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
        ),
        int Function(
          FPDF_PAGE,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
        )
      >('FPDFPage_GetBleedBox');
  late final FPDFPage_GetTrimBox = _library
      .lookupFunction<
        FPDF_BOOL Function(
          FPDF_PAGE,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
        ),
        int Function(
          FPDF_PAGE,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
        )
      >('FPDFPage_GetTrimBox');
  late final FPDFPage_GetArtBox = _library
      .lookupFunction<
        FPDF_BOOL Function(
          FPDF_PAGE,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
        ),
        int Function(
          FPDF_PAGE,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
          ffi.Pointer<ffi.Float>,
        )
      >('FPDFPage_GetArtBox');
  late final FPDF_CreateNewDocument = _library
      .lookupFunction<FPDF_DOCUMENT Function(), FPDF_DOCUMENT Function()>(
        'FPDF_CreateNewDocument',
      );
  late final FPDF_ImportPagesByIndex = _library
      .lookupFunction<
        FPDF_BOOL Function(
          FPDF_DOCUMENT,
          FPDF_DOCUMENT,
          ffi.Pointer<ffi.Int>,
          ffi.UnsignedLong,
          ffi.Int,
        ),
        int Function(
          FPDF_DOCUMENT,
          FPDF_DOCUMENT,
          ffi.Pointer<ffi.Int>,
          int,
          int,
        )
      >('FPDF_ImportPagesByIndex');
  late final FPDF_SaveAsCopy = _library
      .lookupFunction<
        FPDF_BOOL Function(
          FPDF_DOCUMENT,
          ffi.Pointer<FPDF_FILEWRITE>,
          FPDF_DWORD,
        ),
        int Function(FPDF_DOCUMENT, ffi.Pointer<FPDF_FILEWRITE>, int)
      >('FPDF_SaveAsCopy');
  late final FPDF_InitLibrary = _library
      .lookupFunction<ffi.Void Function(), void Function()>('FPDF_InitLibrary');
}
