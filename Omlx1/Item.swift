//
//  Item.swift
//  Omlx1
//
//  Created by Jacques Micheli on 06/12/2026.
//

import Foundation
import SwiftData

@Model
final class Item {
    var timestamp: Date
    
    init(timestamp: Date) {
        self.timestamp = timestamp
    }
}
