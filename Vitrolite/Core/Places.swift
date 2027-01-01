import Foundation

/// A place worth a train ride.
struct Place: Identifiable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Sendable { case eat = "Eat", see = "See", outdoors = "Outdoors", nightOut = "Night out" }
    enum Time: Sendable {
        case morning, afternoon, evening

        static func now(_ date: Date = Date()) -> Time {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/Toronto") ?? .current
            switch calendar.component(.hour, from: date) {
            case 5..<11: return .morning
            case 11..<17: return .afternoon
            default: return .evening
            }
        }
        var phrase: String {
            switch self {
            case .morning: "this morning"
            case .afternoon: "this afternoon"
            case .evening: "tonight"
            }
        }
    }

    let name: String, station: String, kind: Kind, blurb: String, times: [Time]
    var id: String { name }

    static let all: [Place] = [
        Place(name: "CN Tower", station: "Union", kind: .see, blurb: "The view of the city, reached by an indoor walkway from the station.", times: [.afternoon, .evening]),
        Place(name: "St Lawrence Market", station: "King", kind: .eat, blurb: "A big public market hall. Go for a peameal bacon sandwich.", times: [.morning, .afternoon]),
        Place(name: "Hockey Hall of Fame", station: "Union", kind: .see, blurb: "The Stanley Cup, in an old bank building at Yonge and Front.", times: [.afternoon]),
        Place(name: "Harbourfront Centre", station: "Union", kind: .outdoors, blurb: "Lakeside paths, galleries and skating. Streetcars 509 and 510 go there.", times: [.afternoon, .evening]),
        Place(name: "Royal Ontario Museum", station: "Museum", kind: .see, blurb: "Dinosaurs, world cultures and design. Look at the platform columns too.", times: [.afternoon]),
        Place(name: "Art Gallery of Ontario", station: "St Patrick", kind: .see, blurb: "Canadian and European art in a building reworked by Frank Gehry.", times: [.afternoon]),
        Place(name: "Massey Hall", station: "Queen", kind: .nightOut, blurb: "A concert hall from 1894, still one of the best rooms in the city.", times: [.evening]),
        Place(name: "Nathan Phillips Square", station: "Queen", kind: .outdoors, blurb: "City Hall, the Toronto sign and a winter skating rink.", times: [.afternoon, .evening]),
        Place(name: "Roy Thomson Hall", station: "St Andrew", kind: .nightOut, blurb: "Home of the Toronto Symphony Orchestra.", times: [.evening]),
        Place(name: "Four Seasons Centre", station: "Osgoode", kind: .nightOut, blurb: "Opera and ballet, right above the station.", times: [.evening]),
        Place(name: "Kensington Market", station: "St Patrick", kind: .eat, blurb: "Small food shops and vintage stores. Take the 505 streetcar west.", times: [.morning, .afternoon]),
        Place(name: "Allan Gardens", station: "College", kind: .outdoors, blurb: "Victorian glasshouses full of plants. Warm in January.", times: [.morning, .afternoon]),
        Place(name: "Casa Loma", station: "Dupont", kind: .see, blurb: "A 1914 mansion with towers and tunnels, up the Baldwin Steps.", times: [.afternoon]),
        Place(name: "Bata Shoe Museum", station: "St George", kind: .see, blurb: "Footwear from many centuries and cultures.", times: [.afternoon]),
        Place(name: "Koreatown", station: "Christie", kind: .eat, blurb: "Walnut cakes by day, barbecue by night, along Bloor.", times: [.afternoon, .evening]),
        Place(name: "High Park", station: "High Park", kind: .outdoors, blurb: "The big west-end park: trails, a pond and spring cherry blossoms.", times: [.morning, .afternoon]),
        Place(name: "Roncesvalles", station: "Dundas West", kind: .eat, blurb: "Bakeries and cafés on a walkable main street.", times: [.morning, .afternoon]),
        Place(name: "Humber River trail", station: "Old Mill", kind: .outdoors, blurb: "A riverside path that starts beside the station.", times: [.morning, .afternoon]),
        Place(name: "Riverdale Park East", station: "Broadview", kind: .outdoors, blurb: "The best skyline view in the city, especially at sunset.", times: [.afternoon, .evening]),
        Place(name: "Greektown", station: "Chester", kind: .eat, blurb: "Restaurants along the Danforth between Chester and Pape.", times: [.evening]),
        Place(name: "Evergreen Brick Works", station: "Broadview", kind: .outdoors, blurb: "An old quarry turned into ponds, trails and a market.", times: [.morning, .afternoon]),
        Place(name: "Yorkville", station: "Bay", kind: .see, blurb: "Galleries, side streets and expensive window shopping.", times: [.afternoon]),
        Place(name: "Mount Pleasant Cemetery", station: "Davisville", kind: .outdoors, blurb: "A quiet arboretum with a path to the Beltline trail.", times: [.morning, .afternoon]),
        Place(name: "Mel Lastman Square", station: "North York Centre", kind: .outdoors, blurb: "A civic square with winter skating.", times: [.afternoon, .evening]),
        Place(name: "Downsview Park", station: "Downsview Park", kind: .outdoors, blurb: "Open fields and trails on a former air base.", times: [.morning, .afternoon]),
        Place(name: "Aga Khan Museum", station: "Aga Khan Park & Museum", kind: .see, blurb: "Islamic art, with a formal garden and reflecting pools.", times: [.afternoon]),
        Place(name: "Eglinton West \"Little Jamaica\"", station: "Oakwood", kind: .eat, blurb: "Patties, jerk chicken and record shops along Eglinton.", times: [.afternoon, .evening]),
        Place(name: "Humber Arboretum", station: "Humber College", kind: .outdoors, blurb: "Gardens and woodland beside the college.", times: [.morning, .afternoon]),
        Place(name: "Jane and Finch food shops", station: "Jane and Finch", kind: .eat, blurb: "Caribbean, Vietnamese and Latin American takeout.", times: [.afternoon, .evening]),
    ]
}
