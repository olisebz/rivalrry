import SwiftUI
import PhotosUI
import UIKit

/// "More details": one photo per match (Phase 5). Picked from the library and compressed right away.
struct MatchPhotoField: View {
    @Binding var photo: Data?

    @State private var photoItem: PhotosPickerItem?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if let photo, let image = UIImage(data: photo) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
                    .accessibilityLabel("Match photo")
            }
            HStack(spacing: Spacing.m) {
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label(photo == nil ? "Add Photo" : "Change Photo", systemImage: "photo")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.rvTextPrimary)
                        .frame(minHeight: 44)
                }
                if photo != nil {
                    Button("Remove Photo") {
                        photo = nil
                        photoItem = nil
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.rvTextSecondary)
                    .frame(minHeight: 44)
                }
            }
        }
        .onChange(of: photoItem) { _, item in
            Task { await load(item) }
        }
    }

    private func load(_ item: PhotosPickerItem?) async {
        guard let item, let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else { return }
        photo = image.matchPhotoJPEG()
    }
}

extension UIImage {
    /// Max. 1600 px on the long side, JPEG at 70 %: a few hundred KB instead of several MB.
    func matchPhotoJPEG(maxPixels: CGFloat = 1600) -> Data? {
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        let factor = min(1, maxPixels / max(pixels.width, pixels.height))
        let target = CGSize(width: (pixels.width * factor).rounded(), height: (pixels.height * factor).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.7)
    }
}
