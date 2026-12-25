-- | The compiler in the page: the wasm peer's replacement for the server's
-- | `POST /session/compile`. Synthesises the same two modules the server
-- | does, has the compiler worker build them, and answers with the same
-- | `CompileResponse`, so the shell cannot tell which one it spoke to.
-- |
-- | Only the browser runtime exists here: Node and the BEAM need a machine.
module Playground.Frontend.LocalCompiler
  ( compile
  , warm
  , save
  , restore
  ) where

import Prelude

import Control.Promise (Promise, toAffE)
import Data.Argonaut.Core (Json, stringify)
import Data.Argonaut.Parser (jsonParser)
import Data.Codec.Argonaut as CA
import Data.Codec.Argonaut.Record as CAR
import Data.Either (Either(..), hush)
import Data.Maybe (Maybe(..))
import Data.Nullable (Nullable, toMaybe)
import Effect (Effect)
import Effect.Aff (Aff)

import Playground.Session
  ( CellType
  , CompileError(..)
  , CompileRequest(..)
  , CompileResponse(..)
  , cellTypeCodec
  , compileErrorCodec
  , compileRequestCodec
  , nullableStringCodec
  )
import Playground.Synthesize (synthesize)

foreign import _compile :: String -> String -> Effect (Promise Json)
foreign import _warm :: Effect Unit
foreign import _save :: String -> Effect Unit
foreign import _restore :: Effect (Nullable String)

type Outcome =
  { js :: Maybe String
  , errors :: Array CompileError
  , warnings :: Array CompileError
  , types :: Array CellType
  }

outcomeCodec :: CA.JsonCodec Outcome
outcomeCodec = CAR.object "Outcome"
  { js: nullableStringCodec
  , errors: CA.array compileErrorCodec
  , warnings: CA.array compileErrorCodec
  , types: CA.array cellTypeCodec
  }

-- | Start fetching and instantiating the compiler, so the first compile
-- | does not wait for it.
warm :: Effect Unit
warm = _warm

compile :: CompileRequest -> Aff CompileResponse
compile req@(CompileRequest r) = case r.runtime of
  "browser" -> do
    let s = synthesize { purerl: false } req
    raw <- toAffE (_compile s.userSource s.mainSource)
    pure case CA.decode outcomeCodec raw of
      Left e -> respond []
        { js: Nothing
        , errors: [ problem "Transport" ("the compiler worker answered with something undecodable: " <> CA.printJsonDecodeError e) ]
        , warnings: []
        , types: []
        }
      Right o -> respond s.cellLines o
  other -> pure $ respond []
    { js: Nothing
    , errors: [ problem "NoServer" ("The " <> other <> " runtime needs Atelier's server; this page compiles and runs in the browser only.") ]
    , warnings: []
    , types: []
    }
  where
  respond cellLines o = CompileResponse
    { js: o.js
    , warnings: o.warnings
    , errors: o.errors
    , types: o.types
    , cellLines
    , emits: []
    , runtime: r.runtime
    , "module": r."module"
    , cells: r.cells
    }
  problem code message = CompileError { code, filename: Nothing, position: Nothing, message }

-- | The session survives a reload in the browser's own storage, since
-- | there is no server to hold it.
save :: CompileRequest -> Effect Unit
save = _save <<< stringify <<< CA.encode compileRequestCodec

restore :: Effect (Maybe CompileRequest)
restore = do
  stored <- toMaybe <$> _restore
  pure do
    text <- stored
    json <- hush (jsonParser text)
    hush (CA.decode compileRequestCodec json)
