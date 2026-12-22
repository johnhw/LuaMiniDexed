-- animals.lua: 256 animals, one for each board, chosen by its serial
-- number (hardware.serial8): a name told apart by ear and by eye. net.lua
-- names a unit "MiniDexed-Llama.local" when "MiniDexed.local" is another
-- unit's (NET-8).
--
--   animals.of(serial8)    the animal of a serial number's last 8 hex
--                          digits (its last byte: boards made one after
--                          another have different animals); nil if none
--   animals.List           the names
--
-- The order is fixed: a unit's animal is its place in this list. Changing,
-- adding or moving a name renames units on the network, so don't. Every
-- name is letters only (a DNS label) and at most 12 of them.

local M = {}

M.List = {
  "Aardvark", "Albatross", "Alligator", "Alpaca", "Anchovy", "Anteater",
  "Antelope", "Armadillo", "Avocet", "Axolotl", "Baboon", "Badger",
  "Barracuda", "Bat", "Bear", "Beetle", "Beluga", "Bison", "Bittern",
  "Blackbird", "Bluebird", "Bobcat", "Bonobo", "Buffalo", "Bullfrog",
  "Bumblebee", "Bunting", "Butterfly", "Buzzard", "Caiman", "Camel",
  "Capybara", "Caracal", "Cardinal", "Caribou", "Cassowary", "Caterpillar",
  "Catfish", "Chameleon", "Chamois", "Cheetah", "Chickadee", "Chinchilla",
  "Chipmunk", "Cicada", "Civet", "Coati", "Cobra", "Condor", "Coot",
  "Cormorant", "Cougar", "Coyote", "Crab", "Crane", "Cricket", "Crocodile",
  "Crow", "Cuckoo", "Curlew", "Cuttlefish", "Dingo", "Dolphin", "Donkey",
  "Dormouse", "Dove", "Dragonfly", "Duck", "Dugong", "Eagle", "Echidna",
  "Eel", "Egret", "Eland", "Elephant", "Elk", "Emu", "Ermine", "Falcon",
  "Ferret", "Finch", "Firefly", "Flamingo", "Flounder", "Fox", "Frog",
  "Gannet", "Gazelle", "Gecko", "Gerbil", "Gibbon", "Giraffe", "Gnu", "Goat",
  "Goldfinch", "Goose", "Gopher", "Gorilla", "Grasshopper", "Grebe",
  "Grouse", "Gull", "Guppy", "Haddock", "Hamster", "Hare", "Harrier", "Hawk",
  "Hedgehog", "Heron", "Herring", "Hippo", "Horse", "Hummingbird", "Hyena",
  "Ibex", "Ibis", "Iguana", "Impala", "Jackal", "Jackdaw", "Jaguar", "Jay",
  "Jellyfish", "Kangaroo", "Kestrel", "Kingfisher", "Kinkajou", "Kiwi",
  "Koala", "Koi", "Kudu", "Ladybird", "Lapwing", "Lark", "Lemming", "Lemur",
  "Leopard", "Lion", "Lizard", "Llama", "Lobster", "Loris", "Lynx",
  "Lyrebird", "Macaw", "Magpie", "Mallard", "Manatee", "Mandrill", "Mantis",
  "Marmot", "Marten", "Meerkat", "Merlin", "Mink", "Mole", "Mongoose",
  "Moose", "Moth", "Mouse", "Muskrat", "Narwhal", "Newt", "Nightingale",
  "Numbat", "Ocelot", "Octopus", "Okapi", "Opossum", "Orca", "Oriole",
  "Osprey", "Ostrich", "Otter", "Owl", "Oyster", "Panda", "Pangolin",
  "Panther", "Parrot", "Partridge", "Peacock", "Pelican", "Penguin",
  "Pheasant", "Pigeon", "Pika", "Pike", "Platypus", "Plover", "Polecat",
  "Pony", "Porcupine", "Porpoise", "Possum", "Prawn", "Puffin", "Puma",
  "Quail", "Quetzal", "Quokka", "Rabbit", "Raccoon", "Raven", "Reindeer",
  "Robin", "Salamander", "Salmon", "Sandpiper", "Sardine", "Seahorse",
  "Seal", "Shrew", "Shrimp", "Skylark", "Sloth", "Snail", "Sparrow", "Squid",
  "Squirrel", "Starling", "Stingray", "Stoat", "Stork", "Sturgeon",
  "Swallow", "Swan", "Swift", "Tamarin", "Tapir", "Tarsier", "Tern",
  "Thrush", "Tiger", "Toad", "Tortoise", "Toucan", "Trout", "Tuna", "Turkey",
  "Turtle", "Vole", "Vulture", "Wallaby", "Walrus", "Warbler", "Weasel",
  "Whale", "Wolf", "Wombat", "Woodpecker", "Wren", "Yak", "Zebra", "Zebu"
}
assert(#M.List == 256)

function M.of(serial8)
  local n = type(serial8) == "string" and tonumber(serial8:sub(-2), 16)
  return n and M.List[n + 1] or nil
end

return M
