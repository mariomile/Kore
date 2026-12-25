/// What of a page opens or closes.
enum FoldPlace {
    /// Over the text, which travels with it: the properties.
    case header
    /// A section at the page's end: what opened comes up into view.
    case foot
    /// One row of a section there, which stays under the finger.
    case row
}
