# Widget Data Flow

```mermaid
flowchart TD
    subgraph "Vestaboard Cloud API"
        API["GET https://cloud.vestaboard.com/"]
    end

    subgraph "App Group Shared Container"
        direction TB
        GC["~/Library/Group Containers/<br/>group.com.sunderhaus.splitflap/"]
        BOARD["cached_board.json"]
        MANUAL["manual_mode.json"]
        GC --- BOARD
        GC --- MANUAL
    end

    subgraph "Splitflap App"
        direction TB

        subgraph "Normal Mode"
            APP_FETCH["refresh()<br/>Fetches board from API"]
            APP_CACHE_NORMAL["cacheBoardState()<br/>Writes fetched state"]
            APP_FETCH -->|"BoardState"| APP_CACHE_NORMAL
        end

        subgraph "Manual Mode"
            APP_TOGGLE["toggleManualMode()<br/>Enters: caches testPattern<br/>Exits: triggers refresh()"]
            APP_INTERACT["onForwardCell / onReverseCell<br/>Each click or drag writes<br/>animator.targetBoardState"]
            APP_CACHE_MANUAL["cacheBoardState()<br/>Writes interactive state"]
            APP_INTERACT --> APP_CACHE_MANUAL
        end

        APP_RELOAD["WidgetCenter<br/>.reloadAllTimelines()"]
        APP_CACHE_NORMAL --> APP_RELOAD
        APP_TOGGLE --> APP_RELOAD
        APP_CACHE_MANUAL --> APP_RELOAD
    end

    subgraph "Widget Extension"
        direction TB
        WID_TIMELINE["getTimeline()<br/>Reads cached_board.json"]
        WID_ENTRY["VestaboardWidgetEntryView<br/>Renders static BoardView"]
        WID_TIMELINE -->|"BoardState"| WID_ENTRY
    end

    API -->|"JSON response"| APP_FETCH
    APP_CACHE_NORMAL -->|"atomic write"| BOARD
    APP_TOGGLE -->|"atomic write"| MANUAL
    APP_TOGGLE -->|"atomic write"| BOARD
    APP_CACHE_MANUAL -->|"atomic write"| BOARD
    BOARD -->|"file read"| WID_TIMELINE
    APP_RELOAD -.->|"triggers reload"| WID_TIMELINE
```
