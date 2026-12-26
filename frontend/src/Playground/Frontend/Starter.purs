module Playground.Frontend.Starter
  ( Starter
  , Compat
  , starters
  , defaultStarter
  , compatFor
  , findByKey
  ) where

import Prelude

import Data.Array (find) as Array
import Data.Maybe (Maybe(..), fromMaybe)

-- | Runtime-compatibility flags per-starter. Users are free to pick a
-- | starter that doesn't match the current runtime — the compile
-- | fails naturally, which is a useful reveal (e.g. "Aff isn't in
-- | Purerl's package set, here's the actual message the compiler
-- | gives you").
type Compat =
  { browser :: Boolean
  , node :: Boolean
  , purerl :: Boolean
  }

-- | One named starter: module source + cell list + which runtimes
-- | it's known to compile on. `key` is a stable id we use to look
-- | up the starter on selection; `label` is what appears in the UI.
type Starter =
  { key :: String
  , label :: String
  , description :: String
  , compat :: Compat
  , moduleSource :: String
  , cells :: Array { id :: String, kind :: String, source :: String }
  }

compatFor :: String -> Compat -> Boolean
compatFor runtime c = case runtime of
  "browser" -> c.browser
  "node" -> c.node
  "purerl" -> c.purerl
  _ -> false

findByKey :: String -> Maybe Starter
findByKey k = Array.find (\s -> s.key == k) starters

defaultStarter :: Starter
defaultStarter = fromMaybe (unsafeHead starters) (findByKey "monads")
  where
  -- `starters` is non-empty by construction; the Maybe is just to
  -- keep the compiler happy about the key lookup.
  unsafeHead = case _ of
    [] -> { key: "empty", label: "—", description: ""
          , compat: { browser: false, node: false, purerl: false }
          , moduleSource: "module Scratch where\n\nimport Prelude\n"
          , cells: []
          }
    xs -> case Array.find (const true) xs of
      Just s -> s
      Nothing -> unsafeHead []

-- ============================================================
-- Starters
-- ============================================================

starters :: Array Starter
starters =
  [ monadsCross
  , monadsWithAff
  , erlangProcesses
  , worldBubbles
  , chimera
  ]

-- ---- 1. Cross-runtime: Maybe / Array / Either ----
monadsCross :: Starter
monadsCross =
  { key: "monads"
  , label: "Monads: Maybe / Array / Either"
  , description: "Five cells showing do/>>= equivalence and three Monad instances — the same do-shape over uncertainty, non-determinism, error-or-result."
  , compat: { browser: true, node: true, purerl: true }
  , moduleSource:
      "module Scratch where\n\n\
      \import Prelude\n\n\
      \import Data.Maybe (Maybe(..))\n\n\
      \-- Safe division: Nothing on divide-by-zero, Just q otherwise.\n\
      \divSafe :: Int -> Int -> Maybe Int\n\
      \divSafe _ 0 = Nothing\n\
      \divSafe n d = Just (n / d)\n"
  , cells:
      [ { id: "c1", kind: "expr"
        , source: "divSafe 100 5"
        }
      , { id: "c2", kind: "expr"
        , source:
            "do\n\
            \  a <- divSafe 100 5\n\
            \  b <- divSafe 200 a\n\
            \  pure (a + b)"
        }
      , { id: "c3", kind: "expr"
        , source:
            "divSafe 100 5 >>= \\a ->\n\
            \  divSafe 200 a >>= \\b ->\n\
            \    pure (a + b)"
        }
      , { id: "c4", kind: "expr"
        , source:
            "do\n\
            \  x <- [1, 2, 3]\n\
            \  y <- [10, 20]\n\
            \  pure (x + y)"
        }
      , { id: "c5", kind: "expr"
        , source:
            "do\n\
            \  x <- (Right 10 :: Either String Int)\n\
            \  y <- Right 20\n\
            \  pure (x + y)"
        }
      ]
  }

-- ---- 3. Purerl: Erlang processes ----
erlangProcesses :: Starter
erlangProcesses =
  { key: "erlang-processes"
  , label: "Erlang processes (BEAM)"
  , description: "Concurrency via typed processes + message passing — not Aff. Purerl-only; erl-process isn't in the JS package set."
  , compat: { browser: false, node: false, purerl: true }
  , moduleSource:
      "module Scratch where\n\n\
      \import Prelude\n\n\
      \import Effect (Effect)\n\
      \import Effect.Class (liftEffect)\n\
      \import Erl.Process (Process, ProcessM, receive, self, spawn, unsafeRunProcessM, (!))\n\n\
      \-- Echoes whatever it receives back to its spawner.\n\
      \echoActor :: Process Int -> ProcessM Int Unit\n\
      \echoActor parent = do\n\
      \  msg <- receive\n\
      \  liftEffect (parent ! msg)\n\n\
      \-- Spawn echoActor, send it 42, wait for the reply.\n\
      \roundTrip :: Effect Int\n\
      \roundTrip = unsafeRunProcessM do\n\
      \  me <- self\n\
      \  child <- liftEffect (spawn (echoActor me))\n\
      \  liftEffect (child ! 42)\n\
      \  receive\n\n\
      \-- Stateful counter actor: Add / Subtract / Query.\n\
      \data Msg = Add Int | Subtract Int | Query (Process Int)\n\n\
      \counter :: Int -> ProcessM Msg Unit\n\
      \counter n = receive >>= case _ of\n\
      \  Add m -> counter (n + m)\n\
      \  Subtract m -> counter (n - m)\n\
      \  Query reply -> liftEffect (reply ! n)\n\n\
      \runCounter :: Effect Int\n\
      \runCounter = unsafeRunProcessM do\n\
      \  me <- self\n\
      \  c <- liftEffect (spawn (counter 0))\n\
      \  liftEffect do\n\
      \    c ! Add 10\n\
      \    c ! Add 5\n\
      \    c ! Subtract 3\n\
      \    c ! Query me\n\
      \  receive\n"
  , cells:
      [ { id: "c1", kind: "expr"
        , source: "roundTrip"
        }
      , { id: "c2", kind: "expr"
        , source: "runCounter"
        }
      ]
  }

-- ---- 2. Browser/Node: Monads + Aff ----
monadsWithAff :: Starter
monadsWithAff =
  { key: "monads-aff"
  , label: "Monads + Aff"
  , description: "Extends the Monads demo with an Aff cell — the same do-shape, this time async. Works identically on Browser and Node; Purerl has no Aff (BEAM concurrency is the process model)."
  , compat: { browser: true, node: true, purerl: false }
  , moduleSource:
      "module Scratch where\n\n\
      \import Prelude\n\n\
      \import Data.Maybe (Maybe(..))\n\
      \import Data.Time.Duration (Milliseconds(..))\n\
      \import Effect.Aff (Aff, delay)\n\n\
      \divSafe :: Int -> Int -> Maybe Int\n\
      \divSafe _ 0 = Nothing\n\
      \divSafe n d = Just (n / d)\n\n\
      \timedSum :: Aff Int\n\
      \timedSum = do\n\
      \  delay (Milliseconds 25.0)\n\
      \  pure 100\n"
  , cells:
      (monadsCross.cells) <>
      [ { id: "c6", kind: "expr"
        , source:
            "do\n\
            \  a <- timedSum\n\
            \  b <- timedSum\n\
            \  pure (a + b)"
        }
      ]
  }

-- ---- World-map bubbles ----
worldBubbles :: Starter
worldBubbles =
  { key: "world-bubbles"
  , label: "World-map bubbles"
  , description: "245 countries packed by continent, drawn as a Hylograph HATS tree with hover, then set loose under forces."
  , compat: { browser: true, node: true, purerl: false }
  , moduleSource:
      """module Scratch where

-- World-map bubbles — 245 countries (restcountries.com snapshot
-- 2026-04-20).  Each country is packed with value = max(land area,
-- pop/globalDensity); the container therefore reserves room for
-- whichever inner circle is larger, and nothing overflows.
-- Inside each slot: a "land" disc (sized by area) and a crimson
-- "population" disc (sized by pop / globalDensity), the larger drawn
-- first.  The picture is a Hylograph HATS tree (`worldMap`, below), so
-- it is drawn by keys: hover a country, or edit and watch it change.

import Prelude

import Data.Array as Array
import Data.Foldable (foldl)
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..))
import Data.Number (sqrt)
import Data.Number.Format (toString) as Num
import Data.Tuple (Tuple(..))
import DataViz.Layout.Hierarchy.Pack (HierarchyData(..), PackNode(..), defaultPackConfig, hierarchy, pack)
import Data.Int (round, toNumber)
import Data.Nullable (Nullable, toNullable)
import Hylograph.HATS (ElementType(..), HighlightClass(..), TooltipTrigger(..), Tree, elem, forEach, onCoordinatedHighlightWithTooltip, withBehaviors)
import Hylograph.HATS.Friendly as F
import Hylograph.HATS.InterpreterTick (rerender)
import Hylograph.Simulation (Engine(..), SimulationEvent(..), center, collide, dynamic, manyBody, positionX, positionY, runSimulation, setup, static, subscribe, withRadius, withStrength, withX, withY)
import Hylograph.Simulation.HATS (tickUpdate)
import Playground.Runtime (Live(..))


type Country =
  { code :: String
  , name :: String
  , continent :: String
  , areaKm2 :: Number
  , population :: Number
  }

countries :: Array Country
countries = [ { code: "ABW", name: "Aruba", continent: "North America", areaKm2: 180.0, population: 107566.0 }
  , { code: "AFG", name: "Afghanistan", continent: "Asia", areaKm2: 652230.0, population: 43844000.0 }
  , { code: "AGO", name: "Angola", continent: "Africa", areaKm2: 1246700.0, population: 36170961.0 }
  , { code: "AIA", name: "Anguilla", continent: "North America", areaKm2: 91.0, population: 16010.0 }
  , { code: "ALA", name: "Åland Islands", continent: "Europe", areaKm2: 1580.0, population: 30654.0 }
  , { code: "ALB", name: "Albania", continent: "Europe", areaKm2: 28748.0, population: 2363314.0 }
  , { code: "AND", name: "Andorra", continent: "Europe", areaKm2: 468.0, population: 88406.0 }
  , { code: "ARE", name: "United Arab Emirates", continent: "Asia", areaKm2: 83600.0, population: 11294243.0 }
  , { code: "ARG", name: "Argentina", continent: "South America", areaKm2: 2780400.0, population: 46735004.0 }
  , { code: "ARM", name: "Armenia", continent: "Asia", areaKm2: 29743.0, population: 3076200.0 }
  , { code: "ASM", name: "American Samoa", continent: "Oceania", areaKm2: 199.0, population: 49710.0 }
  , { code: "ATG", name: "Antigua and Barbuda", continent: "North America", areaKm2: 442.0, population: 103603.0 }
  , { code: "AUS", name: "Australia", continent: "Oceania", areaKm2: 7692024.0, population: 27536874.0 }
  , { code: "AUT", name: "Austria", continent: "Europe", areaKm2: 83871.0, population: 9200931.0 }
  , { code: "AZE", name: "Azerbaijan", continent: "Asia", areaKm2: 86600.0, population: 10241722.0 }
  , { code: "BDI", name: "Burundi", continent: "Africa", areaKm2: 27834.0, population: 12332788.0 }
  , { code: "BEL", name: "Belgium", continent: "Europe", areaKm2: 30528.0, population: 11825551.0 }
  , { code: "BEN", name: "Benin", continent: "Africa", areaKm2: 112622.0, population: 13224860.0 }
  , { code: "BES", name: "Caribbean Netherlands", continent: "North America", areaKm2: 328.0, population: 31980.0 }
  , { code: "BFA", name: "Burkina Faso", continent: "Africa", areaKm2: 272967.0, population: 24070553.0 }
  , { code: "BGD", name: "Bangladesh", continent: "Asia", areaKm2: 147570.0, population: 169828911.0 }
  , { code: "BGR", name: "Bulgaria", continent: "Europe", areaKm2: 110879.0, population: 6437360.0 }
  , { code: "BHR", name: "Bahrain", continent: "Asia", areaKm2: 765.0, population: 1594654.0 }
  , { code: "BHS", name: "Bahamas", continent: "North America", areaKm2: 13943.0, population: 398165.0 }
  , { code: "BIH", name: "Bosnia and Herzegovina", continent: "Europe", areaKm2: 51209.0, population: 3422000.0 }
  , { code: "BLM", name: "Saint Barthélemy", continent: "North America", areaKm2: 21.0, population: 10562.0 }
  , { code: "BLR", name: "Belarus", continent: "Europe", areaKm2: 207600.0, population: 9109280.0 }
  , { code: "BLZ", name: "Belize", continent: "North America", areaKm2: 22966.0, population: 417634.0 }
  , { code: "BMU", name: "Bermuda", continent: "North America", areaKm2: 54.0, population: 64055.0 }
  , { code: "BOL", name: "Bolivia", continent: "South America", areaKm2: 1098581.0, population: 11365333.0 }
  , { code: "BRA", name: "Brazil", continent: "South America", areaKm2: 8515767.0, population: 213421037.0 }
  , { code: "BRB", name: "Barbados", continent: "North America", areaKm2: 430.0, population: 267800.0 }
  , { code: "BRN", name: "Brunei", continent: "Asia", areaKm2: 5765.0, population: 455500.0 }
  , { code: "BTN", name: "Bhutan", continent: "Asia", areaKm2: 38394.0, population: 784043.0 }
  , { code: "BWA", name: "Botswana", continent: "Africa", areaKm2: 582000.0, population: 2359609.0 }
  , { code: "CAF", name: "Central African Republic", continent: "Africa", areaKm2: 622984.0, population: 6470307.0 }
  , { code: "CAN", name: "Canada", continent: "North America", areaKm2: 9984670.0, population: 41651653.0 }
  , { code: "CCK", name: "Cocos (Keeling) Islands", continent: "Asia", areaKm2: 14.0, population: 593.0 }
  , { code: "CHE", name: "Switzerland", continent: "Europe", areaKm2: 41284.0, population: 9082848.0 }
  , { code: "CHL", name: "Chile", continent: "South America", areaKm2: 756102.0, population: 20206953.0 }
  , { code: "CHN", name: "China", continent: "Asia", areaKm2: 9706961.0, population: 1408280000.0 }
  , { code: "CIV", name: "Ivory Coast", continent: "Africa", areaKm2: 322463.0, population: 31719275.0 }
  , { code: "CMR", name: "Cameroon", continent: "Africa", areaKm2: 475442.0, population: 29442327.0 }
  , { code: "COD", name: "DR Congo", continent: "Africa", areaKm2: 2344858.0, population: 112832000.0 }
  , { code: "COG", name: "Republic of the Congo", continent: "Africa", areaKm2: 342000.0, population: 6142180.0 }
  , { code: "COK", name: "Cook Islands", continent: "Oceania", areaKm2: 236.0, population: 15040.0 }
  , { code: "COL", name: "Colombia", continent: "South America", areaKm2: 1141748.0, population: 53057212.0 }
  , { code: "COM", name: "Comoros", continent: "Africa", areaKm2: 1862.0, population: 919901.0 }
  , { code: "CPV", name: "Cape Verde", continent: "Africa", areaKm2: 4033.0, population: 491233.0 }
  , { code: "CRI", name: "Costa Rica", continent: "North America", areaKm2: 51100.0, population: 5309625.0 }
  , { code: "CUB", name: "Cuba", continent: "North America", areaKm2: 109884.0, population: 9748007.0 }
  , { code: "CUW", name: "Curaçao", continent: "North America", areaKm2: 444.0, population: 156115.0 }
  , { code: "CXR", name: "Christmas Island", continent: "Asia", areaKm2: 135.0, population: 1692.0 }
  , { code: "CYM", name: "Cayman Islands", continent: "North America", areaKm2: 264.0, population: 84738.0 }
  , { code: "CYP", name: "Cyprus", continent: "Europe", areaKm2: 9251.0, population: 1442614.0 }
  , { code: "CZE", name: "Czechia", continent: "Europe", areaKm2: 78865.0, population: 10882341.0 }
  , { code: "DEU", name: "Germany", continent: "Europe", areaKm2: 357114.0, population: 83491249.0 }
  , { code: "DJI", name: "Djibouti", continent: "Africa", areaKm2: 23200.0, population: 1066809.0 }
  , { code: "DMA", name: "Dominica", continent: "North America", areaKm2: 751.0, population: 67408.0 }
  , { code: "DNK", name: "Denmark", continent: "Europe", areaKm2: 43094.0, population: 6011488.0 }
  , { code: "DOM", name: "Dominican Republic", continent: "North America", areaKm2: 48671.0, population: 10771504.0 }
  , { code: "DZA", name: "Algeria", continent: "Africa", areaKm2: 2381741.0, population: 47400000.0 }
  , { code: "ECU", name: "Ecuador", continent: "South America", areaKm2: 276841.0, population: 18103660.0 }
  , { code: "EGY", name: "Egypt", continent: "Africa", areaKm2: 1002450.0, population: 107271260.0 }
  , { code: "ERI", name: "Eritrea", continent: "Africa", areaKm2: 117600.0, population: 3607000.0 }
  , { code: "ESH", name: "Western Sahara", continent: "Africa", areaKm2: 266000.0, population: 600904.0 }
  , { code: "ESP", name: "Spain", continent: "Europe", areaKm2: 505992.0, population: 49315949.0 }
  , { code: "EST", name: "Estonia", continent: "Europe", areaKm2: 45227.0, population: 1369995.0 }
  , { code: "ETH", name: "Ethiopia", continent: "Africa", areaKm2: 1104300.0, population: 111652998.0 }
  , { code: "FIN", name: "Finland", continent: "Europe", areaKm2: 338455.0, population: 5650325.0 }
  , { code: "FJI", name: "Fiji", continent: "Oceania", areaKm2: 18272.0, population: 900869.0 }
  , { code: "FLK", name: "Falkland Islands", continent: "South America", areaKm2: 12173.0, population: 3662.0 }
  , { code: "FRA", name: "France", continent: "Europe", areaKm2: 543908.0, population: 66351959.0 }
  , { code: "FRO", name: "Faroe Islands", continent: "Europe", areaKm2: 1393.0, population: 54885.0 }
  , { code: "FSM", name: "Micronesia", continent: "Oceania", areaKm2: 702.0, population: 105564.0 }
  , { code: "GAB", name: "Gabon", continent: "Africa", areaKm2: 267668.0, population: 2469296.0 }
  , { code: "GBR", name: "United Kingdom", continent: "Europe", areaKm2: 244376.0, population: 69281437.0 }
  , { code: "GEO", name: "Georgia", continent: "Asia", areaKm2: 69700.0, population: 4000921.0 }
  , { code: "GGY", name: "Guernsey", continent: "Europe", areaKm2: 78.0, population: 64781.0 }
  , { code: "GHA", name: "Ghana", continent: "Africa", areaKm2: 238533.0, population: 33742380.0 }
  , { code: "GIB", name: "Gibraltar", continent: "Europe", areaKm2: 6.0, population: 38000.0 }
  , { code: "GIN", name: "Guinea", continent: "Africa", areaKm2: 245857.0, population: 14363931.0 }
  , { code: "GLP", name: "Guadeloupe", continent: "North America", areaKm2: 1628.0, population: 378561.0 }
  , { code: "GMB", name: "Gambia", continent: "Africa", areaKm2: 10689.0, population: 2422712.0 }
  , { code: "GNB", name: "Guinea-Bissau", continent: "Africa", areaKm2: 36125.0, population: 1781308.0 }
  , { code: "GNQ", name: "Equatorial Guinea", continent: "Africa", areaKm2: 28051.0, population: 1668768.0 }
  , { code: "GRC", name: "Greece", continent: "Europe", areaKm2: 131990.0, population: 10400720.0 }
  , { code: "GRD", name: "Grenada", continent: "North America", areaKm2: 344.0, population: 109021.0 }
  , { code: "GRL", name: "Greenland", continent: "North America", areaKm2: 2166086.0, population: 56542.0 }
  , { code: "GTM", name: "Guatemala", continent: "North America", areaKm2: 108889.0, population: 18079810.0 }
  , { code: "GUF", name: "French Guiana", continent: "South America", areaKm2: 83534.0, population: 292354.0 }
  , { code: "GUM", name: "Guam", continent: "Oceania", areaKm2: 549.0, population: 153836.0 }
  , { code: "GUY", name: "Guyana", continent: "South America", areaKm2: 214969.0, population: 772975.0 }
  , { code: "HKG", name: "Hong Kong", continent: "Asia", areaKm2: 1104.0, population: 7527500.0 }
  , { code: "HND", name: "Honduras", continent: "North America", areaKm2: 112492.0, population: 9892632.0 }
  , { code: "HRV", name: "Croatia", continent: "Europe", areaKm2: 56594.0, population: 3866233.0 }
  , { code: "HTI", name: "Haiti", continent: "North America", areaKm2: 27750.0, population: 11867032.0 }
  , { code: "HUN", name: "Hungary", continent: "Europe", areaKm2: 93028.0, population: 9539502.0 }
  , { code: "IDN", name: "Indonesia", continent: "Asia", areaKm2: 1904569.0, population: 284438782.0 }
  , { code: "IMN", name: "Isle of Man", continent: "Europe", areaKm2: 572.0, population: 84530.0 }
  , { code: "IND", name: "India", continent: "Asia", areaKm2: 3287263.0, population: 1417492000.0 }
  , { code: "IOT", name: "British Indian Ocean Territory", continent: "Asia", areaKm2: 60.0, population: 0.0 }
  , { code: "IRL", name: "Ireland", continent: "Europe", areaKm2: 70273.0, population: 5458600.0 }
  , { code: "IRN", name: "Iran", continent: "Asia", areaKm2: 1648195.0, population: 85961000.0 }
  , { code: "IRQ", name: "Iraq", continent: "Asia", areaKm2: 438317.0, population: 46118793.0 }
  , { code: "ISL", name: "Iceland", continent: "Europe", areaKm2: 103000.0, population: 391810.0 }
  , { code: "ISR", name: "Israel", continent: "Asia", areaKm2: 21937.0, population: 10134800.0 }
  , { code: "ITA", name: "Italy", continent: "Europe", areaKm2: 301336.0, population: 58927633.0 }
  , { code: "JAM", name: "Jamaica", continent: "North America", areaKm2: 10991.0, population: 2825544.0 }
  , { code: "JEY", name: "Jersey", continent: "Europe", areaKm2: 116.0, population: 103267.0 }
  , { code: "JOR", name: "Jordan", continent: "Asia", areaKm2: 89342.0, population: 11734000.0 }
  , { code: "JPN", name: "Japan", continent: "Asia", areaKm2: 377930.0, population: 123210000.0 }
  , { code: "KAZ", name: "Kazakhstan", continent: "Asia", areaKm2: 2724900.0, population: 20426568.0 }
  , { code: "KEN", name: "Kenya", continent: "Africa", areaKm2: 580367.0, population: 53330978.0 }
  , { code: "KGZ", name: "Kyrgyzstan", continent: "Asia", areaKm2: 199951.0, population: 7281800.0 }
  , { code: "KHM", name: "Cambodia", continent: "Asia", areaKm2: 181035.0, population: 17577760.0 }
  , { code: "KIR", name: "Kiribati", continent: "Oceania", areaKm2: 811.0, population: 120740.0 }
  , { code: "KNA", name: "Saint Kitts and Nevis", continent: "North America", areaKm2: 261.0, population: 51320.0 }
  , { code: "KOR", name: "South Korea", continent: "Asia", areaKm2: 100210.0, population: 51159889.0 }
  , { code: "KWT", name: "Kuwait", continent: "Asia", areaKm2: 17818.0, population: 4881254.0 }
  , { code: "LAO", name: "Laos", continent: "Asia", areaKm2: 236800.0, population: 7647000.0 }
  , { code: "LBN", name: "Lebanon", continent: "Asia", areaKm2: 10452.0, population: 5490000.0 }
  , { code: "LBR", name: "Liberia", continent: "Africa", areaKm2: 111369.0, population: 5248621.0 }
  , { code: "LBY", name: "Libya", continent: "Africa", areaKm2: 1759540.0, population: 7459000.0 }
  , { code: "LCA", name: "Saint Lucia", continent: "North America", areaKm2: 616.0, population: 184100.0 }
  , { code: "LIE", name: "Liechtenstein", continent: "Europe", areaKm2: 160.0, population: 40900.0 }
  , { code: "LKA", name: "Sri Lanka", continent: "Asia", areaKm2: 65610.0, population: 21763170.0 }
  , { code: "LSO", name: "Lesotho", continent: "Africa", areaKm2: 30355.0, population: 2116427.0 }
  , { code: "LTU", name: "Lithuania", continent: "Europe", areaKm2: 65300.0, population: 2894886.0 }
  , { code: "LUX", name: "Luxembourg", continent: "Europe", areaKm2: 2586.0, population: 681973.0 }
  , { code: "LVA", name: "Latvia", continent: "Europe", areaKm2: 64559.0, population: 1829000.0 }
  , { code: "MAC", name: "Macau", continent: "Asia", areaKm2: 30.0, population: 685900.0 }
  , { code: "MAF", name: "Saint Martin", continent: "North America", areaKm2: 53.0, population: 31496.0 }
  , { code: "MAR", name: "Morocco", continent: "Africa", areaKm2: 446550.0, population: 36828330.0 }
  , { code: "MCO", name: "Monaco", continent: "Europe", areaKm2: 2.0, population: 38423.0 }
  , { code: "MDA", name: "Moldova", continent: "Europe", areaKm2: 33847.0, population: 2749076.0 }
  , { code: "MDG", name: "Madagascar", continent: "Africa", areaKm2: 587041.0, population: 31727042.0 }
  , { code: "MDV", name: "Maldives", continent: "Asia", areaKm2: 300.0, population: 515132.0 }
  , { code: "MEX", name: "Mexico", continent: "North America", areaKm2: 1964375.0, population: 130575786.0 }
  , { code: "MHL", name: "Marshall Islands", continent: "Oceania", areaKm2: 181.0, population: 42418.0 }
  , { code: "MKD", name: "North Macedonia", continent: "Europe", areaKm2: 25713.0, population: 1822612.0 }
  , { code: "MLI", name: "Mali", continent: "Africa", areaKm2: 1240192.0, population: 22395489.0 }
  , { code: "MLT", name: "Malta", continent: "Europe", areaKm2: 316.0, population: 574250.0 }
  , { code: "MMR", name: "Myanmar", continent: "Asia", areaKm2: 676578.0, population: 51316756.0 }
  , { code: "MNE", name: "Montenegro", continent: "Europe", areaKm2: 13812.0, population: 623327.0 }
  , { code: "MNG", name: "Mongolia", continent: "Asia", areaKm2: 1564110.0, population: 3544835.0 }
  , { code: "MNP", name: "Northern Mariana Islands", continent: "Oceania", areaKm2: 464.0, population: 47329.0 }
  , { code: "MOZ", name: "Mozambique", continent: "Africa", areaKm2: 801590.0, population: 34090466.0 }
  , { code: "MRT", name: "Mauritania", continent: "Africa", areaKm2: 1030700.0, population: 4927532.0 }
  , { code: "MSR", name: "Montserrat", continent: "North America", areaKm2: 102.0, population: 4386.0 }
  , { code: "MTQ", name: "Martinique", continent: "North America", areaKm2: 1128.0, population: 349925.0 }
  , { code: "MUS", name: "Mauritius", continent: "Africa", areaKm2: 2040.0, population: 1243741.0 }
  , { code: "MWI", name: "Malawi", continent: "Africa", areaKm2: 118484.0, population: 20734262.0 }
  , { code: "MYS", name: "Malaysia", continent: "Asia", areaKm2: 330803.0, population: 34231700.0 }
  , { code: "MYT", name: "Mayotte", continent: "Africa", areaKm2: 374.0, population: 320901.0 }
  , { code: "NAM", name: "Namibia", continent: "Africa", areaKm2: 825615.0, population: 3022401.0 }
  , { code: "NCL", name: "New Caledonia", continent: "Oceania", areaKm2: 18575.0, population: 264596.0 }
  , { code: "NER", name: "Niger", continent: "Africa", areaKm2: 1267000.0, population: 26312034.0 }
  , { code: "NFK", name: "Norfolk Island", continent: "Oceania", areaKm2: 36.0, population: 2188.0 }
  , { code: "NGA", name: "Nigeria", continent: "Africa", areaKm2: 923768.0, population: 223800000.0 }
  , { code: "NIC", name: "Nicaragua", continent: "North America", areaKm2: 130373.0, population: 6803886.0 }
  , { code: "NIU", name: "Niue", continent: "Oceania", areaKm2: 260.0, population: 1681.0 }
  , { code: "NLD", name: "Netherlands", continent: "Europe", areaKm2: 41865.0, population: 18100436.0 }
  , { code: "NOR", name: "Norway", continent: "Europe", areaKm2: 386224.0, population: 5606944.0 }
  , { code: "NPL", name: "Nepal", continent: "Asia", areaKm2: 147181.0, population: 29911840.0 }
  , { code: "NRU", name: "Nauru", continent: "Oceania", areaKm2: 21.0, population: 11680.0 }
  , { code: "NZL", name: "New Zealand", continent: "Oceania", areaKm2: 268838.0, population: 5324700.0 }
  , { code: "OMN", name: "Oman", continent: "Asia", areaKm2: 309500.0, population: 5343630.0 }
  , { code: "PAK", name: "Pakistan", continent: "Asia", areaKm2: 796095.0, population: 241499431.0 }
  , { code: "PAN", name: "Panama", continent: "North America", areaKm2: 75417.0, population: 4064780.0 }
  , { code: "PCN", name: "Pitcairn Islands", continent: "Oceania", areaKm2: 47.0, population: 35.0 }
  , { code: "PER", name: "Peru", continent: "South America", areaKm2: 1285216.0, population: 34350244.0 }
  , { code: "PHL", name: "Philippines", continent: "Asia", areaKm2: 342353.0, population: 114123600.0 }
  , { code: "PLW", name: "Palau", continent: "Oceania", areaKm2: 459.0, population: 16733.0 }
  , { code: "PNG", name: "Papua New Guinea", continent: "Oceania", areaKm2: 462840.0, population: 11781559.0 }
  , { code: "POL", name: "Poland", continent: "Europe", areaKm2: 312679.0, population: 37392000.0 }
  , { code: "PRI", name: "Puerto Rico", continent: "North America", areaKm2: 8870.0, population: 3203295.0 }
  , { code: "PRK", name: "North Korea", continent: "Asia", areaKm2: 120538.0, population: 25950000.0 }
  , { code: "PRT", name: "Portugal", continent: "Europe", areaKm2: 92090.0, population: 10749635.0 }
  , { code: "PRY", name: "Paraguay", continent: "South America", areaKm2: 406752.0, population: 6109644.0 }
  , { code: "PSE", name: "Palestine", continent: "Asia", areaKm2: 6220.0, population: 5483450.0 }
  , { code: "PYF", name: "French Polynesia", continent: "Oceania", areaKm2: 4167.0, population: 279500.0 }
  , { code: "QAT", name: "Qatar", continent: "Asia", areaKm2: 11586.0, population: 3173024.0 }
  , { code: "REU", name: "Réunion", continent: "Africa", areaKm2: 2511.0, population: 896175.0 }
  , { code: "ROU", name: "Romania", continent: "Europe", areaKm2: 238391.0, population: 19036031.0 }
  , { code: "RUS", name: "Russia", continent: "Asia", areaKm2: 17098246.0, population: 146028325.0 }
  , { code: "RWA", name: "Rwanda", continent: "Africa", areaKm2: 26338.0, population: 14104969.0 }
  , { code: "SAU", name: "Saudi Arabia", continent: "Asia", areaKm2: 2149690.0, population: 35300280.0 }
  , { code: "SDN", name: "Sudan", continent: "Africa", areaKm2: 1886068.0, population: 51662000.0 }
  , { code: "SEN", name: "Senegal", continent: "Africa", areaKm2: 196722.0, population: 18593258.0 }
  , { code: "SGP", name: "Singapore", continent: "Asia", areaKm2: 710.0, population: 6110200.0 }
  , { code: "SHN", name: "Saint Helena, Ascension and Tristan da Cunha", continent: "Africa", areaKm2: 394.0, population: 5651.0 }
  , { code: "SJM", name: "Svalbard and Jan Mayen", continent: "Europe", areaKm2: 61399.0, population: 2530.0 }
  , { code: "SLB", name: "Solomon Islands", continent: "Oceania", areaKm2: 28896.0, population: 750325.0 }
  , { code: "SLE", name: "Sierra Leone", continent: "Africa", areaKm2: 71740.0, population: 9077691.0 }
  , { code: "SLV", name: "El Salvador", continent: "North America", areaKm2: 21041.0, population: 6029976.0 }
  , { code: "SMR", name: "San Marino", continent: "Europe", areaKm2: 61.0, population: 34132.0 }
  , { code: "SOM", name: "Somalia", continent: "Africa", areaKm2: 637657.0, population: 19655000.0 }
  , { code: "SPM", name: "Saint Pierre and Miquelon", continent: "North America", areaKm2: 242.0, population: 5819.0 }
  , { code: "SRB", name: "Serbia", continent: "Europe", areaKm2: 77589.0, population: 6567783.0 }
  , { code: "SSD", name: "South Sudan", continent: "Africa", areaKm2: 619745.0, population: 15786898.0 }
  , { code: "STP", name: "São Tomé and Príncipe", continent: "Africa", areaKm2: 964.0, population: 209607.0 }
  , { code: "SUR", name: "Suriname", continent: "South America", areaKm2: 163820.0, population: 616500.0 }
  , { code: "SVK", name: "Slovakia", continent: "Europe", areaKm2: 49037.0, population: 5413813.0 }
  , { code: "SVN", name: "Slovenia", continent: "Europe", areaKm2: 20273.0, population: 2130638.0 }
  , { code: "SWE", name: "Sweden", continent: "Europe", areaKm2: 450295.0, population: 10605098.0 }
  , { code: "SWZ", name: "Eswatini", continent: "Africa", areaKm2: 17364.0, population: 1235549.0 }
  , { code: "SXM", name: "Sint Maarten", continent: "North America", areaKm2: 34.0, population: 41349.0 }
  , { code: "SYC", name: "Seychelles", continent: "Africa", areaKm2: 452.0, population: 122729.0 }
  , { code: "SYR", name: "Syria", continent: "Asia", areaKm2: 185180.0, population: 25620000.0 }
  , { code: "TCA", name: "Turks and Caicos Islands", continent: "North America", areaKm2: 948.0, population: 50828.0 }
  , { code: "TCD", name: "Chad", continent: "Africa", areaKm2: 1284000.0, population: 19340757.0 }
  , { code: "TGO", name: "Togo", continent: "Africa", areaKm2: 56785.0, population: 8095498.0 }
  , { code: "THA", name: "Thailand", continent: "Asia", areaKm2: 513120.0, population: 65859640.0 }
  , { code: "TJK", name: "Tajikistan", continent: "Asia", areaKm2: 143100.0, population: 10499000.0 }
  , { code: "TKL", name: "Tokelau", continent: "Oceania", areaKm2: 12.0, population: 2608.0 }
  , { code: "TKM", name: "Turkmenistan", continent: "Asia", areaKm2: 488100.0, population: 7057841.0 }
  , { code: "TLS", name: "Timor-Leste", continent: "Oceania", areaKm2: 14874.0, population: 1391221.0 }
  , { code: "TON", name: "Tonga", continent: "Oceania", areaKm2: 747.0, population: 100179.0 }
  , { code: "TTO", name: "Trinidad and Tobago", continent: "North America", areaKm2: 5130.0, population: 1367764.0 }
  , { code: "TUN", name: "Tunisia", continent: "Africa", areaKm2: 163610.0, population: 11972169.0 }
  , { code: "TUR", name: "Turkey", continent: "Asia", areaKm2: 783562.0, population: 85664944.0 }
  , { code: "TUV", name: "Tuvalu", continent: "Oceania", areaKm2: 26.0, population: 10643.0 }
  , { code: "TWN", name: "Taiwan", continent: "Asia", areaKm2: 36197.0, population: 23317031.0 }
  , { code: "TZA", name: "Tanzania", continent: "Africa", areaKm2: 947303.0, population: 68153004.0 }
  , { code: "UGA", name: "Uganda", continent: "Africa", areaKm2: 241550.0, population: 45905417.0 }
  , { code: "UKR", name: "Ukraine", continent: "Europe", areaKm2: 603550.0, population: 32862000.0 }
  , { code: "UMI", name: "United States Minor Outlying Islands", continent: "Oceania", areaKm2: 34.2, population: 0.0 }
  , { code: "UNK", name: "Kosovo", continent: "Europe", areaKm2: 10908.0, population: 1585566.0 }
  , { code: "URY", name: "Uruguay", continent: "South America", areaKm2: 181034.0, population: 3499451.0 }
  , { code: "USA", name: "United States", continent: "North America", areaKm2: 9525067.0, population: 340110988.0 }
  , { code: "UZB", name: "Uzbekistan", continent: "Asia", areaKm2: 447400.0, population: 37859698.0 }
  , { code: "VAT", name: "Vatican City", continent: "Europe", areaKm2: 0.5, population: 882.0 }
  , { code: "VCT", name: "Saint Vincent and the Grenadines", continent: "North America", areaKm2: 389.0, population: 110872.0 }
  , { code: "VEN", name: "Venezuela", continent: "South America", areaKm2: 916445.0, population: 28517000.0 }
  , { code: "VGB", name: "British Virgin Islands", continent: "North America", areaKm2: 151.0, population: 39471.0 }
  , { code: "VIR", name: "United States Virgin Islands", continent: "North America", areaKm2: 347.0, population: 87146.0 }
  , { code: "VNM", name: "Vietnam", continent: "Asia", areaKm2: 331212.0, population: 101343800.0 }
  , { code: "VUT", name: "Vanuatu", continent: "Oceania", areaKm2: 12189.0, population: 321409.0 }
  , { code: "WLF", name: "Wallis and Futuna", continent: "Oceania", areaKm2: 142.0, population: 11620.0 }
  , { code: "WSM", name: "Samoa", continent: "Oceania", areaKm2: 2842.0, population: 205557.0 }
  , { code: "YEM", name: "Yemen", continent: "Asia", areaKm2: 527968.0, population: 32684503.0 }
  , { code: "ZAF", name: "South Africa", continent: "Africa", areaKm2: 1221037.0, population: 63100945.0 }
  , { code: "ZMB", name: "Zambia", continent: "Africa", areaKm2: 752612.0, population: 19693423.0 }
  , { code: "ZWE", name: "Zimbabwe", continent: "Africa", areaKm2: 390757.0, population: 17073087.0 }
  ]

byContinent :: Map String (Array Country)
byContinent = foldl addOne Map.empty countries
  where
  addOne m c = Map.alter (Just <<< addTo c) c.continent m
  addTo c Nothing = [ c ]
  addTo c (Just xs) = Array.snoc xs c

byCode :: Map String Country
byCode = foldl (\m c -> Map.insert c.code c m) Map.empty countries

continentTotals :: Array { continent :: String, n :: Int, areaKm2 :: Number, population :: Number }
continentTotals = map summarise (Map.toUnfoldable byContinent)
  where
  summarise (Tuple k cs) =
    { continent: k
    , n: Array.length cs
    , areaKm2: foldl (\a c -> a + c.areaKm2) 0.0 cs
    , population: foldl (\a c -> a + c.population) 0.0 cs
    }

globalDensity :: Number
globalDensity =
  let totArea = foldl (\a c -> a + c.areaKm2) 0.0 countries
      totPop  = foldl (\a c -> a + c.population) 0.0 countries
  in totPop / totArea

leafValue :: Country -> Number
leafValue c = max c.areaKm2 (c.population / globalDensity)

continentTree :: HierarchyData String
continentTree = HierarchyData
  { data_: "world"
  , value: Nothing
  , children: Just (map continentBranch (Map.toUnfoldable byContinent))
  }
  where
  continentBranch (Tuple name cs) = HierarchyData
    { data_: name
    , value: Nothing
    , children: Just (map countryLeaf cs)
    }
  countryLeaf c = HierarchyData
    { data_: c.code, value: Just (leafValue c), children: Nothing }

packedLayout :: PackNode String
packedLayout = pack
  (defaultPackConfig { size = { width: 800.0, height: 800.0 }, padding = 2.0 })
  (hierarchy continentTree)

contFill :: String -> String
contFill c = case c of
  "Asia"          -> "#c74e4e"
  "Africa"        -> "#d4a017"
  "Europe"        -> "#4a7a9f"
  "North America" -> "#5d8c5d"
  "South America" -> "#9b6bb4"
  "Oceania"       -> "#d48a4a"
  _               -> "#888"

topCodesByArea :: Array String
topCodesByArea =
  let sortDesc xs = Array.sortBy (\a b -> compare b.areaKm2 a.areaKm2) xs
      pick (Tuple _ cs) = Array.take 5 (sortDesc cs)
      pairs = Map.toUnfoldable byContinent :: Array (Tuple String (Array Country))
  in map _.code (Array.concatMap pick pairs)

-- ---- Drawing: a HATS tree ----
-- The picture is a value of type `Tree`: elements, and folds over data
-- with a key for each item.  Hylograph's interpreter draws it in the
-- Render column, and draws the *difference* when you edit: change a
-- colour or the padding above and the circles move to their new places.

-- A country, where the pack layout put it.
type Placed = { country :: Country, x :: Number, y :: Number, r :: Number }

placed :: PackNode String -> Maybe Placed
placed (PackNode n) =
  Map.lookup n.data_ byCode <#> \country -> { country, x: n.x, y: n.y, r: n.r }

continentNodes :: Array (PackNode String)
continentNodes = case packedLayout of
  PackNode world -> world.children

nodeName :: PackNode String -> String
nodeName (PackNode n) = n.data_

describe :: Country -> String
describe c =
  c.name <> ": " <> millions c.areaKm2 <> "M km2, " <> millions c.population <> "M people"
  where
  millions v = Num.toString (toNumber (round (v / 100000.0)) / 10.0)

-- Hovering a country marks it, keeps its continent, and dims the rest.
-- Every element given a behaviour of the same group hears about it.
hover :: Country -> Tree -> Tree
hover c = withBehaviors
  [ onCoordinatedHighlightWithTooltip
      { identify: c.code
      , classify: \hovered ->
          if hovered == c.code then Primary
          else if (Map.lookup hovered byCode <#> _.continent) == Just c.continent then Related
          else Dimmed
      , group: Just "world"
      , tooltip: Just { content: describe c, showWhen: OnHover, borderColor: Just (contFill c.continent) }
      }
  ]

-- Two discs in the country's slot: land area, and population at the
-- world's mean density.  The larger is drawn first.
countryDiscs :: Placed -> Tree
countryDiscs p =
  let leafV = leafValue p.country
      rLand = p.r * sqrt (p.country.areaKm2 / leafV)
      rPeople = p.r * sqrt ((p.country.population / globalDensity) / leafV)
      land = elem Circle
        [ F.cx p.x, F.cy p.y, F.r rLand
        , F.fill (contFill p.country.continent), F.fillOpacity "0.55"
        , F.stroke "#111", F.strokeWidth 0.7
        ] []
      people = elem Circle
        [ F.cx p.x, F.cy p.y, F.r rPeople
        , F.fill "#a01c4c", F.fillOpacity "0.35"
        ] []
  in hover p.country $ elem Group [ F.class_ "country" ]
       (if rPeople > rLand then [ people, land ] else [ land, people ])

codeLabel :: Placed -> Tree
codeLabel p = elem Text
  [ F.x p.x, F.y (p.y + 3.0), F.textAnchor "middle", F.fontSize "9"
  , F.fill "#111", F.fontFamily "system-ui,sans-serif"
  , F.style "paint-order:stroke;stroke:#fff;stroke-width:2px;pointer-events:none"
  , F.attr "textContent" p.country.code
  ] []

continentBubble :: PackNode String -> Tree
continentBubble (PackNode c) =
  let slots = Array.mapMaybe placed c.children
  in elem Group []
       [ elem Circle
           [ F.cx c.x, F.cy c.y, F.r c.r
           , F.fill (contFill c.data_), F.fillOpacity "0.10"
           , F.stroke (contFill c.data_), F.strokeWidth 1.0
           ] []
       , forEach "countries" slots _.country.code countryDiscs
       , forEach "codes" (Array.filter (\p -> Array.elem p.country.code topCodesByArea) slots)
           _.country.code codeLabel
       ]

continentName :: PackNode String -> Tree
continentName (PackNode c) = elem Text
  [ F.x c.x, F.y (c.y - c.r - 4.0), F.textAnchor "middle", F.fontSize "14"
  , F.fontWeight "600", F.fill "#222", F.fontFamily "system-ui,sans-serif"
  , F.attr "textContent" c.data_
  ] []

worldMap :: Tree
worldMap =
  elem SVG [ F.viewBox 0.0 0.0 800.0 800.0 ]
    [ forEach "continents" continentNodes nodeName continentBubble
    , forEach "continent-names" continentNodes nodeName continentName
    ]

-- ---- Something live: the same countries under forces ----
-- `Live` is given the place it may draw in, starts, and returns how to
-- stop.  The bodies start where the pack layout put them; the tree is
-- drawn once, and each tick of the simulation only moves the groups.

type Body =
  { id :: Int, x :: Number, y :: Number, vx :: Number, vy :: Number
  , fx :: Nullable Number, fy :: Nullable Number
  , country :: Country, radius :: Number
  }

bodies :: Array Body
bodies = Array.mapWithIndex body (Array.concatMap slotsOf continentNodes)
  where
  slotsOf (PackNode c) = Array.mapMaybe placed c.children
  body i p =
    { id: i, x: p.x, y: p.y, vx: 0.0, vy: 0.0
    , fx: toNullable Nothing, fy: toNullable Nothing
    , country: p.country, radius: p.r
    }

swarmTree :: Array Body -> Tree
swarmTree bs =
  elem SVG [ F.viewBox 0.0 0.0 800.0 800.0 ]
    [ forEach "bodies" bs (\b -> b.country.code) \b ->
        hover b.country $ elem Group
          [ F.attr "data-id" (show b.id)
          , F.transform ("translate(" <> Num.toString b.x <> "," <> Num.toString b.y <> ")")
          ]
          [ elem Circle
              [ F.r b.radius, F.fill (contFill b.country.continent), F.fillOpacity "0.8"
              , F.stroke "#333", F.strokeWidth 0.5
              ] []
          ]
    ]

swarm :: Live
swarm = Live \selector -> do
  _ <- rerender selector (swarmTree bodies)
  { handle, events } <- runSimulation
    { engine: Pure
    , setup: setup "swarm"
        [ center "centre" # withX (static 400.0) # withY (static 400.0)
        , positionX "towardCx" # withX (static 400.0) # withStrength (static 0.05)
        , positionY "towardCy" # withY (static 400.0) # withStrength (static 0.05)
        , manyBody "repel" # withStrength (static (-8.0))
        , collide "collide" # withRadius (dynamic \b -> b.radius + 1.0) # withStrength (static 0.85)
        ]
    , nodes: bodies
    , links: []
    , container: selector
    , alphaMin: 0.001
    }
  unsubscribe <- subscribe events case _ of
    Tick _ -> handle.getNodes >>= tickUpdate selector
    _ -> pure unit
  pure (unsubscribe *> handle.stop)

"""
  , cells:
      [ { id: "c1", kind: "expr"
        , source:
            """Array.length countries"""
        }
      , { id: "c2", kind: "expr"
        , source:
            """continentTotals"""
        }
      , { id: "c3", kind: "expr"
        , source:
            """{ globalDensity: globalDensity, densestFive: Array.take 5 (Array.sortBy (\a b -> compare (b.population / b.areaKm2) (a.population / a.areaKm2)) countries), sparsestFive: Array.take 5 (Array.sortBy (\a b -> compare (a.population / a.areaKm2) (b.population / b.areaKm2)) countries) }"""
        }
      , { id: "c4", kind: "expr"
        , source:
            """worldMap"""
        }
      , { id: "c5", kind: "expr"
        , source:
            """swarm"""
        }
      ]
  }

-- ---- Chimera: one keyed join, a different form in every room ----
chimera :: Starter
chimera =
  { key: "chimera"
  , label: "Chimera: forms that morph"
  , description: "Six rooms, each drawing its countries as bubbles, tiles or bars. Click a room and the same elements glide into the next form. Needs the in-page compiler."
  , compat: { browser: true, node: false, purerl: false }
  , moduleSource:
      """module Scratch where

-- Chimera: one picture, a different form in every room.
--
-- Each continent is a room, and each room draws its ten most populous
-- countries in a form of its own: packed bubbles, a treemap, or bars.
-- Every country is ONE rectangle with ONE key, whatever the form (a
-- bubble is a square with fully rounded corners).  So when a room
-- changes form its countries are not redrawn, they are *moved*: the
-- same elements glide to their new place and shape.
--
-- Try it: click a room in the second picture to give it the next form.
-- Or edit `startingForms` below and watch the first picture change.
-- Hovering a country marks it in both.

import Prelude

import Data.Array as Array
import Data.Foldable (foldl)
import Data.Int (round, toNumber)
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..), fromMaybe, maybe)
import Data.Number.Format (toString) as Num
import Data.Time.Duration (Milliseconds(..))
import Data.Tuple (Tuple(..))
import DataViz.Layout.Hierarchy.Core as Hierarchy
import DataViz.Layout.Hierarchy.Pack (HierarchyData(..), PackNode(..), defaultPackConfig, hierarchy, pack)
import DataViz.Layout.Hierarchy.Treemap (TreemapNode(..), defaultTreemapConfig, treemap)
import Effect (Effect)
import Effect.Ref as Ref
import Hylograph.HATS (ElementType(..), GUPSpec, HighlightClass(..), TooltipTrigger(..), Tree, elem, forEach, forEachWithGUP, onClick, onCoordinatedHighlightWithTooltip, withBehaviors)
import Hylograph.HATS.Friendly as F
import Hylograph.Transition.Types (Easing(..))
import Playground.Runtime (Live(..), draw)

-- ---- The forms ----

data Form = Bubbles | Tiles | Bars

derive instance eqForm :: Eq Form

formName :: Form -> String
formName = case _ of
  Bubbles -> "bubbles"
  Tiles -> "tiles"
  Bars -> "bars"

nextForm :: Form -> Form
nextForm = case _ of
  Bubbles -> Tiles
  Tiles -> Bars
  Bars -> Bubbles

-- Which form each room starts in.  Change one and watch.
startingForms :: Map String Form
startingForms = Map.fromFoldable
  [ Tuple "Asia" Bubbles
  , Tuple "Africa" Tiles
  , Tuple "Europe" Bars
  , Tuple "North America" Tiles
  , Tuple "South America" Bubbles
  , Tuple "Oceania" Bars
  ]

-- ---- Rooms ----

type Room = { continent :: String, x :: Number, y :: Number, size :: Number }

rooms :: Array Room
rooms = Array.mapWithIndex room
  [ "Asia", "Africa", "Europe", "North America", "South America", "Oceania" ]
  where
  room i continent =
    { continent
    , x: 20.0 + toNumber (i `mod` 3) * 260.0
    , y: 36.0 + toNumber (i / 3) * 276.0
    , size: 240.0
    }

inRoom :: Room -> Array Country
inRoom room = Array.filter (\c -> c.continent == room.continent) countries

-- ---- One shape for every form ----

-- A rectangle with rounded corners.  `rx` at half the side is a circle.
type Shape = { country :: Country, x :: Number, y :: Number, w :: Number, h :: Number, rx :: Number }

shapes :: Form -> Room -> Array Shape
shapes form room = case form of
  Bubbles -> bubbles room
  Tiles -> tiles room
  Bars -> bars room

bubbles :: Room -> Array Shape
bubbles room =
  let leaf c = HierarchyData { data_: c.code, value: Just c.people, children: Nothing }
      tree = HierarchyData { data_: "", value: Nothing, children: Just (map leaf (inRoom room)) }
      config = defaultPackConfig { size = { width: room.size, height: room.size }, padding = 2.0 }
      shape (PackNode n) = Map.lookup n.data_ byCode <#> \country ->
        { country, x: room.x + n.x - n.r, y: room.y + n.y - n.r, w: 2.0 * n.r, h: 2.0 * n.r, rx: n.r }
  in case pack config (hierarchy tree) of
       PackNode root -> Array.mapMaybe shape root.children

-- The treemap's hierarchy is built from any value and a way to find its
-- children: `Nothing` is the room, `Just country` a leaf.
tiles :: Room -> Array Shape
tiles room =
  let children = case _ of
        Nothing -> Just (map Just (inRoom room))
        Just _ -> Nothing
      valued = Hierarchy.sum (Hierarchy.hierarchy Nothing children) (maybe 0.0 _.people)
      config = defaultTreemapConfig { size = { width: room.size, height: room.size }, paddingInner = 2.0 }
      shape (TNode n) = n.data_ <#> \country ->
        { country, x: room.x + n.x0, y: room.y + n.y0, w: n.x1 - n.x0, h: n.y1 - n.y0, rx: 2.0 }
  in case treemap config valued of
       TNode root -> Array.mapMaybe shape root.children

bars :: Room -> Array Shape
bars room =
  let sorted = Array.sortBy (\a b -> compare b.people a.people) (inRoom room)
      most = foldl (\m c -> max m c.people) 1.0 sorted
      row = room.size / toNumber (max 1 (Array.length sorted))
      shape i country =
        { country, x: room.x, y: room.y + toNumber i * row
        , w: max 2.0 (room.size * country.people / most), h: row - 2.0, rx: 0.0
        }
  in Array.mapWithIndex shape sorted

-- ---- The picture ----

colour :: String -> String
colour = case _ of
  "Asia"          -> "#c74e4e"
  "Africa"        -> "#d4a017"
  "Europe"        -> "#4a7a9f"
  "North America" -> "#5d8c5d"
  "South America" -> "#9b6bb4"
  "Oceania"       -> "#d48a4a"
  _               -> "#888"

-- How a kept country gets from where it was to where it is now.
glide :: GUPSpec
glide =
  let over = { duration: Milliseconds 700.0, delay: Nothing, staggerDelay: Just 6.0, easing: Just CubicInOut }
  in { enter: Nothing, update: Just { attrs: [], transition: Just over }, exit: Nothing }

hover :: Country -> Tree -> Tree
hover c = withBehaviors
  [ onCoordinatedHighlightWithTooltip
      { identify: c.code
      , classify: \hovered ->
          if hovered == c.code then Primary
          else if (Map.lookup hovered byCode <#> _.continent) == Just c.continent then Related
          else Dimmed
      , group: Just "chimera"
      , tooltip: Just
          { content: c.name <> ": " <> Num.toString (toNumber (round (c.people / 100000.0)) / 10.0) <> "M people"
          , showWhen: OnHover
          , borderColor: Just (colour c.continent)
          }
      }
  ]

-- The picture for a choice of forms.  `chosen` is what a click on a
-- room does; a picture that is only looked at passes `\_ -> pure unit`.
picture :: Map String Form -> (String -> Effect Unit) -> Tree
picture forms chosen =
  let formOf room = fromMaybe Bubbles (Map.lookup room.continent forms)
      allShapes = Array.concatMap (\room -> shapes (formOf room) room) rooms
      labelled = Array.filter (\s -> s.w > 30.0 && s.h > 12.0) allShapes
  in elem SVG [ F.viewBox 0.0 0.0 800.0 590.0 ]
       [ forEach "rooms" rooms _.continent \room ->
           withBehaviors [ onClick (chosen room.continent) ] $
             elem Group [ F.style "cursor:pointer" ]
               [ elem Rect
                   [ F.x (room.x - 6.0), F.y (room.y - 22.0)
                   , F.width (room.size + 12.0), F.height (room.size + 30.0)
                   , F.fill "#f4f3ee", F.attr "rx" "3"
                   ] []
               , elem Text
                   [ F.x room.x, F.y (room.y - 7.0), F.fontSize "12", F.fontWeight "600"
                   , F.fill "#222", F.fontFamily "system-ui,sans-serif"
                   , F.attr "textContent" (room.continent <> "  ·  " <> formName (formOf room))
                   ] []
               ]
       , forEachWithGUP "countries" allShapes _.country.code
           ( \s -> hover s.country $ withBehaviors [ onClick (chosen s.country.continent) ] $
               elem Rect
                 [ F.x s.x, F.y s.y, F.width s.w, F.height s.h, F.attrNum "rx" s.rx
                 , F.fill (colour s.country.continent), F.fillOpacity "0.75"
                 , F.stroke "#fff", F.strokeWidth 0.5, F.style "cursor:pointer"
                 ] []
           )
           glide
       , forEachWithGUP "codes" labelled _.country.code
           ( \s -> elem Text
               [ F.x (s.x + min 16.0 (s.w / 2.0)), F.y (s.y + s.h / 2.0 + 3.0)
               , F.textAnchor "middle", F.fontSize "9", F.fill "#111"
               , F.fontFamily "system-ui,sans-serif", F.style "pointer-events:none"
               , F.attr "textContent" s.country.code
               ] []
           )
           glide
       ]

-- ---- Something live: click a room for its next form ----

chimera :: Live
chimera = Live \selector -> do
  forms <- Ref.new startingForms
  let
    redraw :: Unit -> Effect Unit
    redraw _ = do
      now <- Ref.read forms
      draw selector $ picture now \continent -> do
        Ref.modify_ (Map.alter (map nextForm) continent) forms
        redraw unit
  redraw unit
  pure (pure unit)

-- ---- Data: the ten most populous countries of each continent ----

type Country = { code :: String, name :: String, continent :: String, area :: Number, people :: Number }

byCode :: Map String Country
byCode = Map.fromFoldable (map (\c -> Tuple c.code c) countries)

countries :: Array Country
countries =
  [ { code: "IND", name: "India", continent: "Asia", area: 3287263.0, people: 1417492000.0 }
  , { code: "CHN", name: "China", continent: "Asia", area: 9706961.0, people: 1408280000.0 }
  , { code: "IDN", name: "Indonesia", continent: "Asia", area: 1904569.0, people: 284438782.0 }
  , { code: "PAK", name: "Pakistan", continent: "Asia", area: 796095.0, people: 241499431.0 }
  , { code: "BGD", name: "Bangladesh", continent: "Asia", area: 147570.0, people: 169828911.0 }
  , { code: "RUS", name: "Russia", continent: "Asia", area: 17098246.0, people: 146028325.0 }
  , { code: "JPN", name: "Japan", continent: "Asia", area: 377930.0, people: 123210000.0 }
  , { code: "PHL", name: "Philippines", continent: "Asia", area: 342353.0, people: 114123600.0 }
  , { code: "VNM", name: "Vietnam", continent: "Asia", area: 331212.0, people: 101343800.0 }
  , { code: "IRN", name: "Iran", continent: "Asia", area: 1648195.0, people: 85961000.0 }
  , { code: "NGA", name: "Nigeria", continent: "Africa", area: 923768.0, people: 223800000.0 }
  , { code: "COD", name: "DR Congo", continent: "Africa", area: 2344858.0, people: 112832000.0 }
  , { code: "ETH", name: "Ethiopia", continent: "Africa", area: 1104300.0, people: 111652998.0 }
  , { code: "EGY", name: "Egypt", continent: "Africa", area: 1002450.0, people: 107271260.0 }
  , { code: "TZA", name: "Tanzania", continent: "Africa", area: 947303.0, people: 68153004.0 }
  , { code: "ZAF", name: "South Africa", continent: "Africa", area: 1221037.0, people: 63100945.0 }
  , { code: "KEN", name: "Kenya", continent: "Africa", area: 580367.0, people: 53330978.0 }
  , { code: "SDN", name: "Sudan", continent: "Africa", area: 1886068.0, people: 51662000.0 }
  , { code: "DZA", name: "Algeria", continent: "Africa", area: 2381741.0, people: 47400000.0 }
  , { code: "UGA", name: "Uganda", continent: "Africa", area: 241550.0, people: 45905417.0 }
  , { code: "DEU", name: "Germany", continent: "Europe", area: 357114.0, people: 83491249.0 }
  , { code: "GBR", name: "United Kingdom", continent: "Europe", area: 244376.0, people: 69281437.0 }
  , { code: "FRA", name: "France", continent: "Europe", area: 543908.0, people: 66351959.0 }
  , { code: "ITA", name: "Italy", continent: "Europe", area: 301336.0, people: 58927633.0 }
  , { code: "ESP", name: "Spain", continent: "Europe", area: 505992.0, people: 49315949.0 }
  , { code: "POL", name: "Poland", continent: "Europe", area: 312679.0, people: 37392000.0 }
  , { code: "UKR", name: "Ukraine", continent: "Europe", area: 603550.0, people: 32862000.0 }
  , { code: "ROU", name: "Romania", continent: "Europe", area: 238391.0, people: 19036031.0 }
  , { code: "NLD", name: "Netherlands", continent: "Europe", area: 41865.0, people: 18100436.0 }
  , { code: "BEL", name: "Belgium", continent: "Europe", area: 30528.0, people: 11825551.0 }
  , { code: "USA", name: "United States", continent: "North America", area: 9525067.0, people: 340110988.0 }
  , { code: "MEX", name: "Mexico", continent: "North America", area: 1964375.0, people: 130575786.0 }
  , { code: "CAN", name: "Canada", continent: "North America", area: 9984670.0, people: 41651653.0 }
  , { code: "GTM", name: "Guatemala", continent: "North America", area: 108889.0, people: 18079810.0 }
  , { code: "HTI", name: "Haiti", continent: "North America", area: 27750.0, people: 11867032.0 }
  , { code: "DOM", name: "Dominican Republic", continent: "North America", area: 48671.0, people: 10771504.0 }
  , { code: "HND", name: "Honduras", continent: "North America", area: 112492.0, people: 9892632.0 }
  , { code: "CUB", name: "Cuba", continent: "North America", area: 109884.0, people: 9748007.0 }
  , { code: "NIC", name: "Nicaragua", continent: "North America", area: 130373.0, people: 6803886.0 }
  , { code: "SLV", name: "El Salvador", continent: "North America", area: 21041.0, people: 6029976.0 }
  , { code: "BRA", name: "Brazil", continent: "South America", area: 8515767.0, people: 213421037.0 }
  , { code: "COL", name: "Colombia", continent: "South America", area: 1141748.0, people: 53057212.0 }
  , { code: "ARG", name: "Argentina", continent: "South America", area: 2780400.0, people: 46735004.0 }
  , { code: "PER", name: "Peru", continent: "South America", area: 1285216.0, people: 34350244.0 }
  , { code: "VEN", name: "Venezuela", continent: "South America", area: 916445.0, people: 28517000.0 }
  , { code: "CHL", name: "Chile", continent: "South America", area: 756102.0, people: 20206953.0 }
  , { code: "ECU", name: "Ecuador", continent: "South America", area: 276841.0, people: 18103660.0 }
  , { code: "BOL", name: "Bolivia", continent: "South America", area: 1098581.0, people: 11365333.0 }
  , { code: "PRY", name: "Paraguay", continent: "South America", area: 406752.0, people: 6109644.0 }
  , { code: "URY", name: "Uruguay", continent: "South America", area: 181034.0, people: 3499451.0 }
  , { code: "AUS", name: "Australia", continent: "Oceania", area: 7692024.0, people: 27536874.0 }
  , { code: "PNG", name: "Papua New Guinea", continent: "Oceania", area: 462840.0, people: 11781559.0 }
  , { code: "NZL", name: "New Zealand", continent: "Oceania", area: 268838.0, people: 5324700.0 }
  , { code: "TLS", name: "Timor-Leste", continent: "Oceania", area: 14874.0, people: 1391221.0 }
  , { code: "FJI", name: "Fiji", continent: "Oceania", area: 18272.0, people: 900869.0 }
  , { code: "SLB", name: "Solomon Islands", continent: "Oceania", area: 28896.0, people: 750325.0 }
  , { code: "VUT", name: "Vanuatu", continent: "Oceania", area: 12189.0, people: 321409.0 }
  , { code: "PYF", name: "French Polynesia", continent: "Oceania", area: 4167.0, people: 279500.0 }
  , { code: "NCL", name: "New Caledonia", continent: "Oceania", area: 18575.0, people: 264596.0 }
  , { code: "WSM", name: "Samoa", continent: "Oceania", area: 2842.0, people: 205557.0 }
  ]
"""
  , cells:
      [ { id: "c1", kind: "expr"
        , source:
            """picture startingForms \_ -> pure unit"""
        }
      , { id: "c2", kind: "expr"
        , source:
            """chimera"""
        }
      , { id: "c3", kind: "expr"
        , source:
            """map (\room -> { room: room.continent, countries: Array.length (inRoom room) }) rooms"""
        }
      ]
  }
