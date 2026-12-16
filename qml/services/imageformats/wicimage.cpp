#include <QByteArray>
#include <QImage>
#include <QImageIOHandler>
#include <QImageIOPlugin>
#include <QIODevice>
#include <QVariant>

#include <array>
#include <cstring>
#include <utility>

#ifdef Q_OS_WIN
#include <windows.h>
#include <wincodec.h>
#endif

// The pictures Qt cannot read on its own but Windows can (the Windows Imaging Component and the codecs the
// OS or the Store installs): WebP, HEIC/HEIF (phone photos), AVIF, TIFF, JPEG XR, DDS and camera RAW. With
// this plugin they reach QImageReader like any other format, so the app's ONE picture decoder
// (platform/qt/QtFrameSource.cpp) reads them on Windows too. A machine without a codec (HEIC needs the
// "HEIF Image Extensions") simply fails that file, as before.
namespace {
// What the bytes ARE, from the container's own magic, so a JPEG renamed .heic is not claimed (Qt's own JPEG
// handler answers it) and a format WIC has no codec for is never sniffed as ours.
QByteArray sniffFormat(QIODevice *device)
{
    if (!device || !device->isReadable())
        return {};
    const QByteArray h = device->peek(16);
    if (h.size() < 12)
        return {};
    if (h.startsWith("RIFF") && h.mid(8, 4) == "WEBP")
        return "webp";
    if (h.mid(4, 4) == "ftyp") {   // ISO base media: the brand says which picture it carries
        const QByteArray brand = h.mid(8, 4);
        if (brand == "avif" || brand == "avis")
            return "avif";
        if (brand == "heic" || brand == "heix" || brand == "hevc" || brand == "hevx" || brand == "heim"
            || brand == "heis" || brand == "mif1" || brand == "msf1")
            return "heic";
        if (brand == "crx ")
            return "cr3";
        return {};
    }
    if (h.startsWith("II\xBC\x01") || h.startsWith("II\xBC\x00"))
        return "jxr";
    if (h.startsWith("DDS "))
        return "dds";
    if (h.startsWith("FUJIFILMCCD-RAW"))
        return "raf";
    if (h.startsWith("IIRO") || h.startsWith("IIRS") || h.startsWith("MMOR"))
        return "orf";
    if (h.startsWith(QByteArray("IIU\0", 4)))
        return "rw2";
    // TIFF, and the RAW formats built on it (DNG, CR2, NEF, ARW): WIC picks the right codec from the bytes.
    if (h.startsWith(QByteArray("II*\0", 4)) || h.startsWith(QByteArray("MM\0*", 4)))
        return "tiff";
    return {};
}

// Every key this plugin answers (wicimage.json lists the same).
constexpr std::array<const char *, 18> kKeys = {
    "webp", "heic", "heif", "avif", "tif", "tiff", "jxr", "wdp", "hdp", "dds",
    "dng",  "cr2",  "cr3",  "nef",  "arw", "orf",  "rw2", "raf"};

bool isOurKey(const QByteArray &format)
{
    for (const char *key : kKeys)
        if (format.compare(key, Qt::CaseInsensitive) == 0)
            return true;
    return false;
}

#ifdef Q_OS_WIN

// A minimal COM ref: the plugin must not pull in a COM wrapper header, and this
// three-line scope is all it needs.
template <typename T>
class Com {
public:
    Com() = default;
    ~Com() { reset(); }
    Com(const Com &) = delete;
    Com &operator=(const Com &) = delete;

    T **put()
    {
        reset();
        return &p_;
    }
    T *get() const { return p_; }
    T *operator->() const { return p_; }
    void reset()
    {
        if (p_)
            p_->Release();
        p_ = nullptr;
    }

private:
    T *p_ = nullptr;
};

class ComScope {
public:
    ComScope() { uninit_ = SUCCEEDED(::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED)); }
    ~ComScope()
    {
        if (uninit_)
            ::CoUninitialize();
    }
    ComScope(const ComScope &) = delete;
    ComScope &operator=(const ComScope &) = delete;

private:
    bool uninit_ = false;
};

// EXIF orientation (1..8) as Qt's transformation — the same table QImageReader uses for JPEG.
QImageIOHandler::Transformations fromExifOrientation(int orientation)
{
    switch (orientation) {
    case 2: return QImageIOHandler::TransformationMirror;
    case 3: return QImageIOHandler::TransformationRotate180;
    case 4: return QImageIOHandler::TransformationFlip;
    case 5: return QImageIOHandler::TransformationFlipAndRotate90;
    case 6: return QImageIOHandler::TransformationRotate90;
    case 7: return QImageIOHandler::TransformationMirrorAndRotate90;
    case 8: return QImageIOHandler::TransformationRotate270;
    default: return QImageIOHandler::TransformationNone;
    }
}

// The picture's stored orientation, through WIC's format-neutral metadata name (a phone's HEIC and a camera's
// RAW keep it in different places; the policy name finds it in either).
QImageIOHandler::Transformations readOrientation(IWICBitmapFrameDecode *frame)
{
    Com<IWICMetadataQueryReader> query;
    if (!frame || FAILED(frame->GetMetadataQueryReader(query.put())))
        return QImageIOHandler::TransformationNone;
    PROPVARIANT value;
    PropVariantInit(&value);
    int orientation = 1;
    if (SUCCEEDED(query->GetMetadataByName(L"System.Photo.Orientation", &value))) {
        if (value.vt == VT_UI2) orientation = value.uiVal;
        else if (value.vt == VT_UI4) orientation = static_cast<int>(value.ulVal);
    }
    PropVariantClear(&value);
    return fromExifOrientation(orientation);
}

struct WicPicture {
    QImage image;
    QImageIOHandler::Transformations transformation = QImageIOHandler::TransformationNone;
};

// WIC sniffs the container itself, so this is a real "can I decode this?" and
// not an extension check. `pixels` false reads the orientation only (no decode).
WicPicture decodeWic(const QByteArray &bytes, bool pixels)
{
    if (bytes.isEmpty())
        return {};

    ComScope com;
    Com<IWICImagingFactory> factory;
    if (FAILED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                                  IID_PPV_ARGS(factory.put()))))
        return {};

    HGLOBAL memory = ::GlobalAlloc(GMEM_MOVEABLE, static_cast<SIZE_T>(bytes.size()));
    if (!memory)
        return {};
    void *target = ::GlobalLock(memory);
    if (!target) {
        ::GlobalFree(memory);
        return {};
    }
    std::memcpy(target, bytes.constData(), static_cast<size_t>(bytes.size()));
    ::GlobalUnlock(memory);
    Com<IStream> stream;
    if (FAILED(::CreateStreamOnHGlobal(memory, TRUE, stream.put()))) {
        ::GlobalFree(memory);
        return {};
    }

    Com<IWICBitmapDecoder> decoder;
    if (FAILED(factory->CreateDecoderFromStream(stream.get(), nullptr, WICDecodeMetadataCacheOnLoad,
                                               decoder.put())))
        return {};
    Com<IWICBitmapFrameDecode> frame;
    if (FAILED(decoder->GetFrame(0, frame.put())))
        return {};
    WicPicture out;
    out.transformation = readOrientation(frame.get());
    if (!pixels)
        return out;
    UINT width = 0, height = 0;
    if (FAILED(frame->GetSize(&width, &height)) || !width || !height)
        return {};

    Com<IWICFormatConverter> converter;
    if (FAILED(factory->CreateFormatConverter(converter.put())) ||
        FAILED(converter->Initialize(frame.get(), GUID_WICPixelFormat32bppBGRA,
                                     WICBitmapDitherTypeNone, nullptr, 0.0,
                                     WICBitmapPaletteTypeCustom)))
        return {};

    QImage image(static_cast<int>(width), static_cast<int>(height), QImage::Format_ARGB32);
    if (image.isNull())
        return {};
    if (FAILED(converter->CopyPixels(nullptr, static_cast<UINT>(image.bytesPerLine()),
                                     static_cast<UINT>(image.sizeInBytes()), image.bits())))
        return {};
    out.image = std::move(image);
    return out;
}

#endif // Q_OS_WIN

// The handler Qt asks for one of our formats. canRead() is the cheap sniff; read() is the one decode, on
// whatever thread Qt called us from. The stored orientation is answered as ImageTransformation, so
// QImageReader's autoTransform turns a phone photo upright (QtFrameSource asks for it).
class WicImageHandler : public QImageIOHandler
{
public:
    explicit WicImageHandler(QIODevice *device) : device_(device) {}

    bool canRead() const override
    {
        const QByteArray format = sniffFormat(device_);
        if (format.isEmpty())
            return false;
        setFormat(format);
        return true;
    }

    bool read(QImage *image) override
    {
        if (!load())
            return false;
#ifdef Q_OS_WIN
        WicPicture decoded = decodeWic(bytes_, true);
        transformation_ = decoded.transformation;
        transformationKnown_ = true;
        if (decoded.image.isNull())
            return false;
        *image = std::move(decoded.image);
        return true;
#else
        return false;
#endif
    }

    bool supportsOption(ImageOption option) const override { return option == ImageTransformation; }

    QVariant option(ImageOption option) const override
    {
        if (option != ImageTransformation)
            return {};
#ifdef Q_OS_WIN
        // Asked before read(): the orientation alone, without decoding the pixels.
        if (!transformationKnown_ && const_cast<WicImageHandler *>(this)->load()) {
            transformation_ = decodeWic(bytes_, false).transformation;
            transformationKnown_ = true;
        }
#endif
        return int(transformation_);
    }

private:
    // The file's bytes, read once (WIC decodes from memory), from the start whatever Qt has peeked.
    bool load()
    {
        if (!bytes_.isEmpty())
            return true;
        if (!device_ || !device_->isReadable() || !device_->seek(0))
            return false;
        bytes_ = device_->readAll();
        return !bytes_.isEmpty();
    }

    QIODevice *device_ = nullptr;
    QByteArray bytes_;
    mutable Transformations transformation_ = TransformationNone;
    mutable bool transformationKnown_ = false;
};
} // namespace

class WicImagePlugin : public QImageIOPlugin
{
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QImageIOHandlerFactoryInterface_iid FILE "wicimage.json")

public:
    Capabilities capabilities(QIODevice *device, const QByteArray &format) const override
    {
        if (format.isEmpty())
            return sniffFormat(device).isEmpty() ? Capabilities() : CanRead;
        return isOurKey(format) ? CanRead : Capabilities();
    }

    QImageIOHandler *create(QIODevice *device, const QByteArray &format = QByteArray()) const override
    {
        // The format argument can be empty (Qt probes by content) or only the file's extension, so the
        // handler answers canRead() from the bytes rather than trusting it.
        if (!format.isEmpty() && !isOurKey(format))
            return nullptr;
        auto *handler = new WicImageHandler(device);
        if (!handler->canRead()) {
            delete handler;
            return nullptr;
        }
        return handler;
    }
};

#include "wicimage.moc"