# What's new pictures

`<version>/<title>-light.jpg` and `-dark.jpg`: the picture of a
`- **[Icon] Title:** text` line in `CHANGELOG.md`, which then has a page of its
own in What's new. From a screenshot of the real app on the test vault, cut
close to the feature:

    scripts/whats-new.py stage iphone light <screenshot> <x,y,width,height> <version> "<title>"
    scripts/whats-new.py check iphone

A line without a picture still ships: it is told on the last page.
