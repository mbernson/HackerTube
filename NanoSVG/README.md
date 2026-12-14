# NanoSVG-Swift

A minimal Swift wrapper around the [NanoSVG library](https://github.com/memononen/nanosvg/).

The main type is `NanoSVGRenderer`, which renders SVG data into a `CGImage`. Therefore, this library is not tied to UIKit or AppKit.

## Usage

Example:

```swift
let renderer = NanoSVGRenderer(dpi: 96)
let url = Bundle.main.url(forResource: "tiger", withExtension: "svg")!
let svgData = try Data(contentsOf: url)
let cgImage = try renderer.render(
    svgData: data, 
    targetSize: CGSize(width: 512, height: 512),
    scale: 1.0
)
let uiImage = UIImage(cgImage: cgImage)
```

## License

The NanoSVG code is vendored into this library. NanoSVG is licensed under [zlib license](https://raw.githubusercontent.com/memononen/nanosvg/refs/heads/master/LICENSE.txt)
