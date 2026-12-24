import Foundation

/// Working with whole objects: copies of a selection, added pictures, and the order of the shapes.
extension AnnoDocument {
    /// The given shapes in their order, with the bindings among them. An arrow bound to a shape that is
    /// left out keeps the ends it shows now.
    func group(_ ids: Set<AnnoShapeID>) -> Snapshot {
        let inner = bindings.filter { ids.contains($0.arrowId) && ids.contains($0.toId) }
        let members = shapes.filter { ids.contains($0.id) }.map { shape in
            detached(shape, from: bindings(from: shape.id).filter { !inner.contains($0) }.map(\.terminal))
        }
        return Snapshot(shapes: members, bindings: inner)
    }

    private func detached(_ arrow: AnnoShape, from terminals: [ArrowTerminal]) -> AnnoShape {
        guard !terminals.isEmpty, var props = arrow.arrowProps,
              let info = arrowInfo(arrow.id), info.isValid else { return arrow }
        props.start = terminals.contains(.start) ? info.start.point : info.start.handle
        props.end = terminals.contains(.end) ? info.end.point : info.end.handle
        if let arc = info.handleArc {
            // The same circle between the new ends: the bend is how far its middle stands off their line.
            let start = Vec.angle(arc.center, props.start), end = Vec.angle(arc.center, props.end)
            let sweep = props.bend < 0 ? clockwiseAngleDist(start, end) : counterClockwiseAngleDist(start, end)
            props.bend = arc.radius * (1 - cos(sweep / 2)) * (props.bend < 0 ? -1 : 1)
        }
        var arrow = arrow
        arrow.kind = .arrow(props)
        return arrow
    }
}

extension AnnoEditor {
    /// Adds a copy of a group, with ids of its own, and selects it. Undo is up to the caller.
    func insert(_ group: AnnoDocument.Snapshot, dx: Double = 0, dy: Double = 0) {
        var ids: [AnnoShapeID: AnnoShapeID] = [:]
        for var shape in group.shapes {
            let copy = AnnoShapeID()
            ids[shape.id] = copy
            shape.id = copy
            shape.x += dx
            shape.y += dy
            document.add(shape)
        }
        for var binding in group.bindings {
            guard let arrow = ids[binding.arrowId], let target = ids[binding.toId] else { continue }
            binding.arrowId = arrow
            binding.toId = target
            document.setBinding(binding)
        }
        tool = .select
        selectedIds = Set(ids.values)
        notifyChanged()
    }

    func duplicateSelected() {
        guard !selectedIds.isEmpty else { return }
        paste(document.group(selectedIds))
    }

    /// Pastes a group as one undo step: where it came from, a little further for every copy that already
    /// lies there, or in the middle when that place is outside this picture.
    func paste(_ group: AnnoDocument.Snapshot) {
        guard let first = group.shapes.first else { return }
        let step = pageDistance(forScreen: 16)
        var offset = Vec(0, 0)
        while document.shapes.contains(where: {
            Vec.distMin(Vec($0.x, $0.y), Vec(first.x + offset.x, first.y + offset.y), step / 2)
        }) {
            offset = Vec.addXY(offset, step, step)
        }
        markUndo()
        insert(group, dx: offset.x, dy: offset.y)

        let center = Box.common(selectedIds.compactMap(document.pageBounds)).center
        guard !page.containsPoint(center) else { return }
        for id in selectedIds {
            document.update(id) { shape in
                shape.x += page.midX - center.x
                shape.y += page.midY - center.y
            }
        }
        notifyChanged()
    }

    /// Puts a picture on the canvas, centred on `point`. It keeps its own size unless it would hide the
    /// image below it.
    func addPicture(_ picture: AnnoPicture, size: CGSize, at point: Vec) {
        let width = Double(size.width), height = Double(size.height)
        let scale = Swift.min(1, page.w * 0.8 / width, page.h * 0.8 / height)
        let props = ImageProps(w: width * scale, h: height * scale, picture: picture)
        markUndo()
        // Whole pixels, so a picture at its own size is exported without resampling.
        insert(AnnoDocument.Snapshot(shapes: [AnnoShape(
            x: (point.x - props.w / 2).rounded(),
            y: (point.y - props.h / 2).rounded(),
            kind: .image(props)
        )], bindings: []))
    }

    func orderSelected(toFront: Bool) {
        guard !selectedIds.isEmpty else { return }
        markUndo()
        if toFront { document.bringToFront(selectedIds) } else { document.sendToBack(selectedIds) }
        notifyChanged()
    }

    /// The image's extent in page space.
    var page: Box { Box(0, 0, Double(viewport.imageSize.width), Double(viewport.imageSize.height)) }
}
