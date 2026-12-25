import ClatterKit
import Foundation

// Developer tool for tuning the switches. Nothing in the app depends on it.
let arguments = Array(CommandLine.arguments.dropFirst())
switch (arguments.first, arguments.dropFirst().first) {
case ("measure", _): measure()
case ("judge", _): try judge()
case ("delay", _): measureDelay()
case ("picture", let path?): try drawPicture(to: URL(filePath: path))
case ("icon", let path?): try drawIcon(to: URL(filePath: path))
case ("export", let path?): try export(to: URL(filePath: path))
default:
    print("""
    usage: clatter-lab measure            loudness, brightness and length of every switch
           clatter-lab judge              what macOS's own sound recognizer hears in each switch
           clatter-lab delay              time from key press to speaker, silently
           clatter-lab picture <file.png> spectrograms of every switch
           clatter-lab export <folder>    a typed sentence per switch, as .wav files
           clatter-lab icon <folder>      the app icon, for iconutil
    """)
}
