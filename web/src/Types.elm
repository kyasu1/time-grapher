module Types exposing
    ( Connection(..)
    , ConnectionSource(..)
    , Phase(..)
    , EndReason(..)
    , Warning
    , Row
    , Measurement
    , Point
    , RateLine
    , Event(..)
    , Orientation(..)
    , PrintPosition(..)
    , Settings
    )

import Array exposing (Array)


type Connection
    = Unsupported
    | Disconnected
    | Connecting
    | Connected
    | Disconnecting
    | Reconnecting


type ConnectionSource
    = Usb
    | Server


type Phase
    = Idle
    | Armed
    | Measuring
    | Ended EndReason


type EndReason
    = Completed
    | StoppedEarly
    | StoppedInApp
    | TimedOut
    | ConnectionLost
    | ReplayEnded


type alias Warning =
    { code : String
    , count : Int
    }


type alias Row =
    { index : Int
    , path : String
    , separator : Bool
    , bytes : List Int
    }


type alias Measurement =
    { phase : Phase
    , rows : Array Row
    , condition : String
    , warnings : List Warning
    , beats : Float
    }


type alias Point =
    { beat : Float
    , column : Float
    }


type alias RateLine =
    { id : Int
    , start : Point
    , end : Point
    }


type Event
    = RowReceived (List Int)
    | TextLine (List Int)
    | ProtocolWarning Warning


type Orientation
    = Horizontal
    | Vertical


type PrintPosition
    = LeftOrTop
    | Center
    | RightOrBottom


type alias Settings =
    { version : Int
    , orientation : Orientation
    , scale : Float
    , autoScroll : Bool
    , showTicks : Bool
    , showRateLines : Bool
    , notifyFinish : Bool
    , printPosition : PrintPosition
    , autoConnect : Bool
    , connectionSource : Maybe ConnectionSource
    , serverAddress : String
    }
