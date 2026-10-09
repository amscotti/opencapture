import Foundation
import OCCore
import OCUIEditor
import Testing

@Suite struct SupportedOpenTypesTests {
    @Test func imageFilesAccepted() {
        #expect(SupportedMediaTypes.isImageFile(URL(fileURLWithPath: "/tmp/a.png")))
        #expect(SupportedMediaTypes.isImageFile(URL(fileURLWithPath: "/tmp/b.JPG")))
        #expect(!SupportedMediaTypes.isImageFile(URL(fileURLWithPath: "/tmp/c.txt")))
        #expect(!SupportedMediaTypes.isImageFile(URL(fileURLWithPath: "/tmp/d.ocproj")))
        #expect(!SupportedMediaTypes.isImageFile(URL(string: "https://example.com/a.png")!))
    }

    @Test func openableCoversImagesMoviesAndProjects() {
        #expect(SupportedMediaTypes.isOpenable(URL(fileURLWithPath: "/tmp/a.heic")))
        #expect(SupportedMediaTypes.isOpenable(URL(fileURLWithPath: "/tmp/b.ocproj")))
        #expect(SupportedMediaTypes.isOpenable(URL(fileURLWithPath: "/tmp/c.mp4")))
        #expect(!SupportedMediaTypes.isOpenable(URL(fileURLWithPath: "/tmp/d.txt")))
    }

    @Test func movieFilesRouteToImportTrim() {
        #expect(SupportedMediaTypes.isMovieFile(URL(fileURLWithPath: "/tmp/a.mp4")))
        #expect(SupportedMediaTypes.isMovieFile(URL(fileURLWithPath: "/tmp/b.MOV")))
        #expect(SupportedMediaTypes.isMovieFile(URL(fileURLWithPath: "/tmp/c.m4v")))
        #expect(!SupportedMediaTypes.isMovieFile(URL(fileURLWithPath: "/tmp/d.png")))
        #expect(!SupportedMediaTypes.isMovieFile(URL(fileURLWithPath: "/tmp/e.gif")))
        #expect(!SupportedMediaTypes.isMovieFile(URL(string: "https://example.com/a.mp4")!))
    }

    @Test func pickerTypesCoverExtensions() {
        #expect(!SupportedOpenTypes.imageContentTypes.isEmpty)
        #expect(
            SupportedOpenTypes.movieContentTypes.count == SupportedMediaTypes.movieExtensions.count)
    }
}
