enum PanelState: Equatable {
    case closed, hoverOpen, pinned
    mutating func click() { self = self == .pinned ? .closed : .pinned }
    mutating func enter() { if self == .closed { self = .hoverOpen } }
    mutating func leave() { if self == .hoverOpen { self = .closed } }
}
