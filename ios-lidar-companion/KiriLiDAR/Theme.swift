import SwiftUI

enum StudioTheme {
    static let canvas = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.078, green: 0.090, blue: 0.110, alpha: 1) // #14171C
            : UIColor(red: 0.965, green: 0.961, blue: 0.949, alpha: 1) // #F6F5F2
    })

    static let surface = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.110, green: 0.125, blue: 0.157, alpha: 1) // #1C2028
            : UIColor.white
    })

    static let primaryText = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.941, green: 0.949, blue: 0.961, alpha: 1) // #F0F2F5
            : UIColor(red: 0.110, green: 0.129, blue: 0.153, alpha: 1) // #1C2127
    })

    static let secondaryText = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.616, green: 0.655, blue: 0.710, alpha: 1) // #9DA7B5
            : UIColor(red: 0.322, green: 0.357, blue: 0.400, alpha: 1) // #525B66
    })

    static let border = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.176, green: 0.204, blue: 0.251, alpha: 1) // #2D3440
            : UIColor(red: 0.867, green: 0.855, blue: 0.824, alpha: 1) // #DDDAD2
    })

    static let accent = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.078, green: 0.722, blue: 0.651, alpha: 1) // #14B8A6
            : UIColor(red: 0.059, green: 0.463, blue: 0.431, alpha: 1) // #0F766E
    })

    static let accentInk = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.016, green: 0.184, blue: 0.180, alpha: 1) // #042F2E
            : UIColor.white
    })
}
