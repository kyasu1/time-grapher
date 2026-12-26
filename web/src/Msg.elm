module Msg exposing (Msg(..), DragState(..), SaveDialog, PlaybackState)

import Array exposing (Array)
import Bytes
import File exposing (File)
import Ports exposing (FromJs)
import Time
import Types exposing (Orientation, PrintPosition, RateLine)


type Msg
    = NoOp
    | FromJs Ports.FromJs
    | ConnectPressed
    | DisconnectPressed
    | ResetPressed
    | TitleChanged String
    | SetOrientation Orientation
    | SetScale Float
    | ToggleAutoScroll
    | ToggleShowTicks
    | ToggleShowRateLines
    | ToggleNotifyFinish
    | ToggleAutoConnect
    | SetPrintPosition PrintPosition
    | SavePressed
    | SaveFilenameChanged String
    | SaveDialogCancelled
    | SaveDialogConfirmed
    | CopyPressed
    | PrintPressed
    | SaveCapturePressed
    | ClearCapturePressed
    | CaptureFileSelected (Array File)
    | PlaybackTick Time.Posix
    | Tick Time.Posix
    | DeleteRateLine Int
    | DeleteAllRateLines
    | PointerDown Float Float
    | PointerMove Float Float
    | PointerUp
    | RateLineKey Int Int String
    | DismissNotice
    | ShowSaveDialog
    | FileLoaded Bytes.Bytes
    | BeatTime Time.Posix


type DragState
    = NotDragging
    | Creating { start : Types.Point }
    | MovingHandle { id : Int, isStart : Bool, offsetBeat : Float, offsetColumn : Float }


type alias SaveDialog =
    { filename : String
    , initial : String
    }


type alias PlaybackState =
    { queue : List (List Int)
    , playing : Bool
    }
