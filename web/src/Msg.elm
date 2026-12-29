module Msg exposing (Msg(..), DragState(..), SaveDialog, ConnectDialog)

import Array exposing (Array)
import Bytes
import File exposing (File)
import Ports exposing (FromJs)
import Time
import Types exposing (ConnectionSource, Orientation, Point, PrintPosition)


type Msg
    = NoOp
    | FromJs FromJs
    | ConnectPressed
    | DisconnectPressed
    | ChangeSourcePressed
    | ConnectSourceSelected ConnectionSource
    | ConnectAddressChanged String
    | ConnectDialogConfirmed
    | ConnectDialogCancelled
    | WaitPressed
    | ResetPressed
    | RecoverPressed
    | TitleChanged String
    | SetOrientation Orientation
    | SetScale Float
    | ToggleAutoScroll
    | ToggleSevenBeat
    | ToggleShowTicks
    | ToggleShowRateLines
    | ToggleNotifyFinish
    | ToggleAutoConnect
    | SetPrintPosition PrintPosition
    | SavePressed
    | OpenSaveDialog Time.Zone Time.Posix
    | SaveFilenameChanged String
    | SaveDialogCancelled
    | SaveDialogConfirmed
    | CopyPressed
    | PrintPressed
    | SaveCapturePressed
    | ClearCapturePressed
    | CaptureFileSelected (Array File)
    | FileLoaded Bytes.Bytes
    | ReplayMeasurement Int
    | PlaybackTick
    | Tick Time.Posix
    | BeatTime Time.Posix
    | SelectRateLine Int
    | DeleteRateLine Int
    | DeleteAllRateLines
    | PointerDown Float Float
    | PointerMove Float Float
    | PointerUp
    | RateLineKey Int Bool String Bool
    | DismissNotice


type DragState
    = NotDragging
    | Creating { start : Point, current : Point }
    | MovingHandle { id : Int, isStart : Bool, offsetBeat : Float, offsetColumn : Float }


type alias SaveDialog =
    { filename : String
    , initial : String
    }


type alias ConnectDialog =
    { source : ConnectionSource
    , address : String
    , thenArm : Bool
    , error : Maybe String
    }
