module Playground.User where

import Prelude

import Data.Maybe (Maybe(..))
import Data.Time.Duration (Milliseconds(..))
import Effect.Aff (Aff, delay)

divSafe :: Int -> Int -> Maybe Int
divSafe _ 0 = Nothing
divSafe n d = Just (n / d)

timedSum :: Aff Int
timedSum = do
  delay (Milliseconds 25.0)
  pure 100


foo = 1.0
bar = 1
